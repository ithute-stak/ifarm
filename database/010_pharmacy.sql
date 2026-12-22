SET LOCAL search_path=ifarm,public;

-- Clinic stock is separate from food lots and does not enter the produce market.
CREATE TABLE clinic_batch (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL REFERENCES organisation,
 item uuid NOT NULL REFERENCES supply_item, supplier label NOT NULL, code label NOT NULL,
 expiry date NOT NULL, received integer NOT NULL CHECK(received>0),
 remaining integer NOT NULL CHECK(remaining BETWEEN 0 AND received),
 quarantined_at timestamptz, reason label, received_by uuid NOT NULL REFERENCES account,
 created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(org_id,item,code),
 CHECK((quarantined_at IS NULL)=(reason IS NULL))
);
CREATE TABLE clinic_catalogue (
 item uuid PRIMARY KEY REFERENCES supply_item,
 kind text NOT NULL CHECK(kind IN ('vaccination','treatment'))
);
WITH samples AS (
 INSERT INTO supply_item(name,manufacturer,approval_ref) VALUES
 ('Training pack A','iFarm simulation','DEMO-A'),('Training pack B','iFarm simulation','DEMO-B')
 RETURNING id,approval_ref
)
INSERT INTO clinic_catalogue SELECT id,CASE WHEN approval_ref='DEMO-A' THEN 'vaccination' ELSE 'treatment' END FROM samples;

CREATE TABLE clinic_order (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), referral_id uuid NOT NULL REFERENCES referral,
 batch uuid NOT NULL REFERENCES clinic_batch, packs integer NOT NULL CHECK(packs>0),
 issued_by uuid NOT NULL REFERENCES account, issued_at timestamptz NOT NULL DEFAULT now(),
 cancelled_at timestamptz, dispensed_at timestamptz, care_event uuid UNIQUE REFERENCES animal_event,
 CHECK((dispensed_at IS NULL)=(care_event IS NULL)), CHECK(num_nonnulls(cancelled_at,dispensed_at)<=1)
);
CREATE UNIQUE INDEX clinic_once ON clinic_order(referral_id) WHERE cancelled_at IS NULL;
CREATE INDEX ON clinic_order(batch);
CREATE TABLE clinic_request (
 org_id uuid REFERENCES organisation, person uuid REFERENCES account, request_id uuid,
 fingerprint text NOT NULL, result uuid NOT NULL, PRIMARY KEY(org_id,person,request_id)
);

-- A precaution for the simulation, with no automatic clearance deadline.
CREATE TABLE care_hold (
 care_event uuid PRIMARY KEY REFERENCES animal_event, flag uuid UNIQUE NOT NULL REFERENCES animal_flag,
 cleared_by uuid REFERENCES professional, evidence label,
 CHECK((cleared_by IS NULL)=(evidence IS NULL))
);
CREATE FUNCTION hold_after_visit() RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE f uuid;
BEGIN
 PERFORM FROM animal WHERE id=NEW.animal_id FOR UPDATE;
 INSERT INTO animal_flag(animal_id,reason,reporter_id)
 VALUES(NEW.animal_id,'Veterinary review required',NEW.author_id) RETURNING id INTO f;
 INSERT INTO care_hold(care_event,flag) VALUES(NEW.id,f);
 UPDATE animal_listing SET closed_at=clock_timestamp() WHERE animal_id=NEW.animal_id AND closed_at IS NULL;
 UPDATE transfer SET cancelled_at=clock_timestamp() WHERE animal_id=NEW.animal_id
 AND completed_at IS NULL AND cancelled_at IS NULL AND listing_id IS NOT NULL;
 RETURN NEW;
END$$;
CREATE TRIGGER visit_block AFTER INSERT ON animal_event FOR EACH ROW
 WHEN (NEW.kind IN ('treatment','vaccination')) EXECUTE FUNCTION hold_after_visit();

-- Restricted to the test operator, who checks evidence outside the application.
CREATE FUNCTION clear_care_hold(k uuid, clinician uuid, proof label) RETURNS void LANGUAGE plpgsql
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE v available_vet; f uuid; target uuid;
BEGIN
 SELECT a.id INTO STRICT target FROM animal a JOIN animal_event e ON e.animal_id=a.id WHERE e.id=k FOR UPDATE OF a;
 SELECT p.* INTO STRICT v FROM available_vet p JOIN referral r ON r.professional_id=p.id
 JOIN health_case h ON h.id=r.health_case_id WHERE h.care_event=k AND p.id=clinician;
 IF proof IS NULL THEN RAISE EXCEPTION 'missing evidence'; END IF;
 UPDATE care_hold SET cleared_by=clinician,evidence=proof WHERE care_event=k AND cleared_by IS NULL RETURNING flag INTO STRICT f;
 UPDATE animal_flag SET closed_at=clock_timestamp() WHERE id=f AND animal_id=target AND closed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'invalid hold'; END IF;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(v.org_id,v.account_id,'clear','care_hold',k);
END$$;

CREATE FUNCTION clinic_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor();
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
 IF NOT EXISTS(SELECT FROM available_vet WHERE org_id=o AND account_id=u) THEN
  RETURN jsonb_build_object('enabled',false);
 END IF;
 RETURN jsonb_build_object('enabled',true,'today',(now() AT TIME ZONE 'Africa/Maseru')::date,
 'items',ARRAY(SELECT jsonb_build_object('id',i.id,'name',i.name,'kind',c.kind)
 FROM clinic_catalogue c JOIN supply_item i ON c.item=i.id ORDER BY i.name),
 'batches',ARRAY(SELECT jsonb_build_object('id',b.id,'name',i.name,'code',b.code,'supplier',b.supplier,
 'expiry',b.expiry,'received',b.received,'remaining',b.remaining,'reason',b.reason)
 FROM clinic_batch b JOIN supply_item i ON b.item=i.id WHERE b.org_id=o ORDER BY b.expiry,b.code),
 'orders',ARRAY(SELECT jsonb_build_object('id',q.id,'referral',q.referral_id,'batch',q.batch,'packs',q.packs)
 FROM clinic_order q JOIN open_vet_referral x ON x.id=q.referral_id JOIN available_vet v ON v.id=x.professional_id
 WHERE q.cancelled_at IS NULL AND q.dispensed_at IS NULL AND v.org_id=o AND v.account_id=u AND q.issued_by=u),
 'history',ARRAY(SELECT jsonb_build_object('name',i.name,'code',b.code,'packs',q.packs,'day',q.dispensed_at)
 FROM clinic_order q JOIN clinic_batch b ON b.id=q.batch JOIN supply_item i ON i.id=b.item
 WHERE b.org_id=o AND q.dispensed_at IS NOT NULL ORDER BY q.dispensed_at DESC));
END$$;

CREATE FUNCTION clinic_action(req uuid, hash_in text, b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); op text:=b->>'action';
 today date:=(clock_timestamp() AT TIME ZONE 'Africa/Maseru')::date;
 prior clinic_request; stock clinic_batch; q clinic_order; k uuid; rid uuid; bid uuid;
 n integer:=(b->>'packs')::integer; visit jsonb; entity_name text:='clinic_order';
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM available_vet WHERE org_id=o AND account_id=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,7));
 SELECT * INTO prior FROM clinic_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op='receive' THEN
  IF (b->>'expiry')::date<today OR NOT EXISTS(SELECT FROM clinic_catalogue WHERE item=(b->>'item')::uuid)
  THEN RAISE EXCEPTION 'invalid batch' USING ERRCODE='22023'; END IF;
  INSERT INTO clinic_batch(org_id,item,supplier,code,expiry,received,remaining,received_by)
  VALUES(o,(b->>'item')::uuid,b->>'supplier',upper(b->>'code'),(b->>'expiry')::date,n,n,u) RETURNING id INTO k;
  entity_name:='clinic_batch';
 ELSIF op='quarantine' THEN
  UPDATE clinic_batch SET quarantined_at=clock_timestamp(),reason=b->>'reason'
  WHERE id=(b->>'batch')::uuid AND org_id=o AND quarantined_at IS NULL RETURNING id INTO k;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  entity_name:='clinic_batch';
 ELSIF op IN ('authorise','cancel','dispense') THEN
  IF op='authorise' THEN
   rid:=(b->>'referral')::uuid; bid:=(b->>'batch')::uuid;
  ELSE
   SELECT * INTO q FROM clinic_order WHERE id=(b->>'order')::uuid AND issued_by=u
    AND cancelled_at IS NULL AND dispensed_at IS NULL FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
   k:=q.id; rid:=q.referral_id; bid:=q.batch; n:=q.packs;
  END IF;
  SELECT * INTO stock FROM clinic_batch WHERE id=bid AND org_id=o FOR UPDATE;
  IF NOT FOUND OR NOT EXISTS(SELECT FROM open_vet_referral x JOIN available_vet p ON p.id=x.professional_id
   WHERE x.id=rid AND p.org_id=o AND p.account_id=u) THEN RAISE EXCEPTION 'denied'; END IF;
  IF op='cancel' THEN
   UPDATE clinic_order SET cancelled_at=now() WHERE id=k;
  ELSIF stock.expiry<today OR stock.quarantined_at IS NOT NULL OR stock.remaining<n THEN
   RAISE EXCEPTION 'unavailable batch';
  ELSIF op='authorise' THEN
   INSERT INTO clinic_order(referral_id,batch,packs,issued_by) VALUES(rid,bid,n,u) RETURNING id INTO k;
  ELSE
   SELECT jsonb_build_object('action','review','referral',rid,'assessment',b->>'assessment',
    'day',today,'due',b->>'due','kind',c.kind,'record',i.name||' · batch '||stock.code||' · packs '||n)
   INTO STRICT visit FROM clinic_catalogue c JOIN supply_item i ON i.id=c.item WHERE c.item=stock.item;
   -- Reuse the custody, practitioner and consent checks under the animal lock.
   PERFORM health_action(gen_random_uuid(),hash_in,visit);
   UPDATE clinic_batch SET remaining=remaining-n WHERE id=bid;
   UPDATE clinic_order SET dispensed_at=clock_timestamp(),care_event=h.care_event
    FROM health_case h JOIN referral r ON h.id=r.health_case_id WHERE clinic_order.id=k AND r.id=rid;
  END IF;
 ELSE RAISE EXCEPTION 'denied';
 END IF;
 INSERT INTO clinic_request VALUES(o,u,req,hash_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,entity_name,k);
 RETURN k;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION clinic_book(),clinic_action(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
