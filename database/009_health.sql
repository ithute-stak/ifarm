SET LOCAL search_path=ifarm,public;

-- A pilot application references a simulated external credential. No uploads.
ALTER TABLE professional ADD COLUMN district_id uuid REFERENCES district,
 ADD COLUMN practice_name label, ADD COLUMN evidence_ref label;
ALTER TABLE health_case ADD COLUMN custody uuid REFERENCES ownership,
 ADD COLUMN assessment label, ADD COLUMN care_event uuid UNIQUE REFERENCES animal_event;
ALTER TABLE animal_event ADD COLUMN follow_up date CHECK(follow_up>event_date);
CREATE TABLE health_request(
 org_id uuid REFERENCES organisation, person uuid REFERENCES account, request_id uuid,
 fingerprint text NOT NULL, result uuid NOT NULL, PRIMARY KEY(org_id,person,request_id)
);

CREATE VIEW available_vet AS
 SELECT p.* FROM professional p JOIN account a ON a.id=p.account_id
 JOIN organisation o ON o.id=p.org_id
 WHERE p.verified_by IS NOT NULL AND p.district_id IS NOT NULL AND a.enabled AND o.active
 AND p.valid_to>=(clock_timestamp() AT TIME ZONE 'Africa/Maseru')::date
 AND EXISTS(SELECT FROM membership m WHERE m.org_id=p.org_id AND m.account_id=p.account_id
 AND m.revoked_at IS NULL AND m.role_code IN ('owner','buyer'));

CREATE VIEW open_vet_referral AS
 SELECT r.id,r.health_case_id,r.professional_id FROM referral r
 JOIN available_vet v ON v.id=r.professional_id JOIN consent c ON c.id=r.consent_id
 JOIN health_case h ON h.id=r.health_case_id JOIN ownership s ON s.id=h.custody
 WHERE c.org_id=h.org_id AND c.recipient_id=v.org_id AND c.purpose='case:'||h.id::text
 AND s.ends_at IS NULL AND s.owner_id=h.org_id AND s.animal_id=h.animal_id
 AND c.revoked_at IS NULL AND r.withdrawn_at IS NULL AND h.closed_at IS NULL
 AND least(c.expires_at,r.expires_at)>clock_timestamp();

-- Operator only. Verification is a human decision in an isolated pilot.
CREATE FUNCTION verify_vet(k uuid, reviewer uuid) RETURNS void LANGUAGE plpgsql
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE p professional;
BEGIN
 SELECT * INTO STRICT p FROM professional WHERE id=k FOR UPDATE;
 IF p.district_id IS NULL OR p.verified_by IS NOT NULL OR p.account_id=reviewer
 OR p.valid_to<(now() AT TIME ZONE 'Africa/Maseru')::date
 OR NOT EXISTS(SELECT FROM account WHERE id=reviewer AND enabled)
 OR EXISTS(SELECT FROM membership WHERE org_id=p.org_id AND account_id=reviewer AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'independent review required'; END IF;
 UPDATE professional SET verified_by=reviewer WHERE id=k;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(p.org_id,reviewer,'verify','professional',k);
END$$;

CREATE FUNCTION health_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor();
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
 'today',(now() AT TIME ZONE 'Africa/Maseru')::date,
 'applications',ARRAY(SELECT jsonb_build_object('id',p.id,'name',p.practice_name,'species',p.specialty,
 'until',p.valid_to,'verified',p.verified_by IS NOT NULL) FROM professional p
 WHERE p.org_id=o AND p.account_id=u AND p.district_id IS NOT NULL),
 'vets',ARRAY(SELECT jsonb_build_object('id',v.id,'name',v.practice_name,'species',v.specialty,'district',d.name)
 FROM available_vet v JOIN district d ON v.district_id=d.id WHERE v.org_id<>o AND v.account_id<>u ORDER BY d.name,v.practice_name),
 'animals',ARRAY(SELECT jsonb_build_object('id',a.id,'number',a.passport_no,'species',a.species,
 'tag',(SELECT tag FROM animal_tag WHERE animal_id=a.id AND retired_at IS NULL ORDER BY created_at LIMIT 1))
 FROM animal a JOIN ownership s ON s.animal_id=a.id WHERE s.owner_id=o AND s.ends_at IS NULL AND a.ended_on IS NULL),
 'cases',ARRAY(SELECT jsonb_build_object('id',r.id,'number',a.passport_no,'notes',h.observations,
 'priority',h.priority,'provider',p.practice_name,'expires',r.expires_at,'assessment',h.assessment,
 'status',CASE WHEN r.withdrawn_at IS NOT NULL THEN 'Withdrawn' WHEN h.closed_at IS NOT NULL THEN 'Reviewed'
 WHEN x.id IS NOT NULL THEN 'Shared' ELSE 'Inactive' END)
 FROM referral r JOIN health_case h ON h.id=r.health_case_id JOIN animal a ON a.id=h.animal_id
 JOIN professional p ON p.id=r.professional_id LEFT JOIN open_vet_referral x ON x.id=r.id
 WHERE h.org_id=o AND h.custody IS NOT NULL ORDER BY r.created_at DESC),
 'inbox',ARRAY(SELECT jsonb_build_object('id',x.id,'species',a.species,'notes',h.observations,'priority',h.priority)
 FROM open_vet_referral x JOIN professional p ON p.id=x.professional_id
 JOIN health_case h ON h.id=x.health_case_id JOIN animal a ON a.id=h.animal_id
 WHERE p.account_id=u AND p.org_id=o ORDER BY (h.priority='urgent') DESC,h.created_at),
 'records',ARRAY(SELECT jsonb_build_object('number',a.passport_no,'day',e.event_date,'kind',e.kind,
 'notes',e.details,'due',e.follow_up) FROM ownership s JOIN animal a ON s.animal_id=a.id
 JOIN animal_event e ON e.animal_id=a.id WHERE s.owner_id=o AND s.ends_at IS NULL
 AND e.kind IN ('vaccination','treatment','examination') ORDER BY e.event_date DESC,e.created_at DESC));
END$$;

CREATE FUNCTION health_action(req uuid, fingerprint_in text, b jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); op text:=b->>'action'; prior health_request;
 today date:=(now() AT TIME ZONE 'Africa/Maseru')::date; k uuid; doc uuid; p professional;
 a animal; s ownership; cid uuid; consent_key uuid; r referral; event_key uuid;
 expiry timestamptz:=now()+interval '168 hours';
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,6));
 SELECT * INTO prior FROM health_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>fingerprint_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op='apply' THEN
  IF (b->>'until')::date<today THEN RAISE EXCEPTION 'expired' USING ERRCODE='22023'; END IF;
  INSERT INTO document(org_id,object_key,sha256,media_type,uploaded_by)
  VALUES(o,'pilot-reference/'||gen_random_uuid(),encode(sha256(convert_to(b->>'evidence','UTF8')),'hex'),'text/plain',u) RETURNING id INTO doc;
  INSERT INTO professional(org_id,account_id,specialty,issuer,licence,valid_to,document_id,district_id,practice_name,evidence_ref)
  VALUES(o,u,b->>'species',upper(b->>'issuer'),upper(b->>'licence'),(b->>'until')::date,doc,
  (SELECT id FROM district WHERE name=b->>'district' AND country='LS'),b->>'name',b->>'evidence') RETURNING id INTO k;
  IF EXISTS(SELECT FROM professional WHERE id=k AND district_id IS NULL) THEN RAISE EXCEPTION 'invalid district' USING ERRCODE='22023'; END IF;
 ELSIF op='refer' THEN
  SELECT * INTO a FROM animal WHERE id=(b->>'animal')::uuid AND ended_on IS NULL FOR UPDATE;
  SELECT * INTO s FROM ownership WHERE animal_id=a.id AND owner_id=o AND ends_at IS NULL;
  IF NOT FOUND OR (b->>'consent')::boolean IS DISTINCT FROM TRUE THEN RAISE EXCEPTION 'denied'; END IF;
  SELECT * INTO p FROM available_vet WHERE id=(b->>'provider')::uuid AND specialty=a.species AND org_id<>o AND account_id<>u;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  INSERT INTO health_case(org_id,animal_id,custody,observations,priority)
  VALUES(o,a.id,s.id,b->>'notes',b->>'priority') RETURNING id INTO cid;
  INSERT INTO consent(org_id,account_id,recipient_id,purpose,policy_version,expires_at)
  VALUES(o,u,p.org_id,'case:'||cid::text,'pilot-v1',expiry) RETURNING id INTO consent_key;
  INSERT INTO referral(health_case_id,professional_id,consent_id,expires_at)
  VALUES(cid,p.id,consent_key,expiry) RETURNING id INTO k;
 ELSIF op IN ('withdraw','review') THEN
  k:=(b->>'referral')::uuid;
  SELECT an.* INTO a FROM animal an JOIN health_case h ON h.animal_id=an.id JOIN referral f ON f.health_case_id=h.id
  WHERE f.id=k AND h.custody IS NOT NULL FOR UPDATE OF an;
  SELECT * INTO r FROM referral WHERE id=k FOR UPDATE;
  IF a.id IS NULL OR r.withdrawn_at IS NOT NULL THEN RAISE EXCEPTION 'denied'; END IF;
  IF op='withdraw' THEN
   UPDATE health_case SET closed_at=now() WHERE id=r.health_case_id AND org_id=o AND closed_at IS NULL;
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
   UPDATE consent SET revoked_at=now() WHERE id=r.consent_id;
   UPDATE referral SET withdrawn_at=now() WHERE id=k;
  ELSE
   PERFORM FROM professional WHERE id=r.professional_id AND account_id=u AND org_id=o FOR UPDATE;
   IF NOT FOUND OR a.ended_on IS NOT NULL OR NOT EXISTS(SELECT FROM open_vet_referral WHERE id=k)
   THEN RAISE EXCEPTION 'denied'; END IF;
   IF (b->>'day')::date NOT BETWEEN a.born AND today OR (b->>'day')::date<(r.created_at AT TIME ZONE 'Africa/Maseru')::date
   THEN RAISE EXCEPTION 'invalid date' USING ERRCODE='22023'; END IF;
   INSERT INTO animal_event(animal_id,source_id,kind,event_date,details,author_id,follow_up)
   VALUES(a.id,o,b->>'kind',(b->>'day')::date,b->>'record',u,(b->>'due')::date) RETURNING id INTO event_key;
   UPDATE health_case SET closed_at=now(),care_event=event_key,assessment=b->>'assessment' WHERE id=r.health_case_id;
  END IF;
 ELSE RAISE EXCEPTION 'denied';
 END IF;
 INSERT INTO health_request VALUES(o,u,req,fingerprint_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,CASE WHEN op='apply' THEN 'professional' ELSE 'referral' END,k);
 RETURN k;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION health_book(),health_action(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
