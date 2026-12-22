SET LOCAL search_path=ifarm,public;
-- No external destinations, API keys, or borrower identity fields in this pilot.
CREATE TABLE finance_partner (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), person uuid NOT NULL REFERENCES login_profile,
 title label NOT NULL, kind text NOT NULL CHECK(kind IN ('loan','insurance')),
 valid_to date NOT NULL, disabled_at timestamptz, UNIQUE(person,kind), UNIQUE(title,kind)
);
ALTER TABLE finance_request ADD COLUMN partner_id uuid REFERENCES finance_partner,
 ADD COLUMN amount_minor money_minor, ADD COLUMN purpose label, ADD COLUMN reviewed_at timestamptz;
CREATE INDEX ON finance_request(partner_id,state);
CREATE TABLE finance_command(
 org_id uuid REFERENCES organisation, person uuid REFERENCES account, request_id uuid,
 fingerprint text NOT NULL, result uuid NOT NULL, PRIMARY KEY(org_id,person,request_id)
);
CREATE VIEW finance_directory AS
 SELECT p.id,p.title,p.person,p.kind,l.home AS org_id FROM finance_partner p
 JOIN login_profile l ON l.person=p.person JOIN account a ON a.id=p.person JOIN organisation o ON o.id=l.home
 WHERE p.disabled_at IS NULL AND p.valid_to>=(clock_timestamp() AT TIME ZONE 'Africa/Maseru')::date
 AND o.active AND a.enabled AND EXISTS(SELECT FROM membership m WHERE m.org_id=l.home AND m.account_id=p.person
 AND m.revoked_at IS NULL AND m.role_code IN ('owner','buyer'));

CREATE VIEW finance_access AS
 SELECT f.id,p.person,p.org_id FROM finance_request f JOIN finance_directory p ON p.id=f.partner_id
 JOIN consent c ON c.id=f.consent_id JOIN organisation farm ON farm.id=f.org_id
 JOIN account a ON a.id=c.account_id
 WHERE c.org_id=f.org_id AND c.recipient_id=p.org_id AND c.purpose='finance:'||f.id::text
 AND c.policy_version='pilot-v1' AND c.expires_at>clock_timestamp() AND c.revoked_at IS NULL
 AND p.kind=f.kind AND f.state IN ('submitted','reviewing') AND farm.active AND a.enabled
 AND EXISTS(SELECT FROM membership WHERE org_id=f.org_id AND account_id=c.account_id AND role_code='owner' AND revoked_at IS NULL);

-- Only the local simulator writes this provider namespace. A mismatch blocks a retry.
CREATE UNIQUE INDEX ipay_demo_once ON payment(sale_id)
 WHERE provider='ipay-simulation' AND state<>'declined';
CREATE VIEW finance_sales AS
 SELECT s.id,s.org_id,s.buyer_id,sum(l.total_minor) AS amount
 FROM sale s JOIN sale_line l ON l.sale_id=s.id
 WHERE s.state='collected' AND s.currency='LSL' GROUP BY s.id
 HAVING sum(l.total_minor) BETWEEN 1 AND 9007199254740990;

CREATE FUNCTION finance_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); own boolean:=allowed(ARRAY['owner']);
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object('owner',own,
 'partners',ARRAY(SELECT jsonb_build_object('id',p.id,'name',p.title,'kind',p.kind)
 FROM finance_directory p WHERE own AND p.org_id<>o AND p.person<>u ORDER BY p.title),
 'requests',ARRAY(SELECT jsonb_build_object('id',f.id,'kind',f.kind,'name',p.title,'purpose',f.purpose,
 'amount',f.amount_minor,'until',c.expires_at,'state',CASE WHEN f.state IN ('submitted','reviewing')
 AND NOT EXISTS(SELECT FROM finance_access x WHERE x.id=f.id) THEN 'inactive' ELSE f.state END)
 FROM finance_request f JOIN finance_partner p ON f.partner_id=p.id JOIN consent c ON c.id=f.consent_id
 WHERE own AND f.org_id=o ORDER BY f.created_at DESC),
 'inbox',ARRAY(SELECT jsonb_build_object('id',f.id,'kind',f.kind,'purpose',f.purpose,'amount',f.amount_minor,
 'state',f.state,'until',c.expires_at)
 FROM finance_access x JOIN finance_request f ON f.id=x.id JOIN consent c ON c.id=f.consent_id
 WHERE x.person=u AND x.org_id=o ORDER BY f.created_at),
 'sales',ARRAY(SELECT jsonb_build_object('id',s.id,'amount',s.amount)
 FROM finance_sales s WHERE s.buyer_id=o AND NOT EXISTS(SELECT FROM payment p WHERE p.sale_id=s.id
 AND p.provider='ipay-simulation' AND p.state<>'declined') ORDER BY s.id),
 'history',ARRAY(SELECT jsonb_build_object('id',p.id,'reference',p.external_ref,'amount',p.amount_minor,
 'sale',p.sale_id,'seller',p.org_id=o,'state',p.state,'variance',r.variance_minor,'reviewed',r.reviewed_at)
 FROM payment p JOIN sale s ON s.id=p.sale_id LEFT JOIN reconciliation r ON r.payment_id=p.id
 WHERE p.provider='ipay-simulation' AND o IN (s.buyer_id,p.org_id) ORDER BY p.created_at DESC));
END$$;

CREATE FUNCTION finance_action(req uuid,hash_in text,b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); op text:=b->>'action'; prior finance_command;
 k uuid; p finance_directory; c uuid; f finance_request; s finance_sales; scenario text:=b->>'scenario';
 ref text; outcome text; category text:='finance_request';
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,12));
 SELECT * INTO prior FROM finance_command WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op='submit' THEN
  SELECT * INTO p FROM finance_directory WHERE id=(b->>'partner')::uuid AND kind=b->>'kind' AND org_id<>o AND person<>u;
  IF NOT FOUND OR NOT allowed(ARRAY['owner']) OR (b->>'consent')::boolean IS DISTINCT FROM TRUE
  THEN RAISE EXCEPTION 'denied'; END IF;
  k:=gen_random_uuid();
  INSERT INTO consent(org_id,account_id,recipient_id,purpose,policy_version,expires_at)
  VALUES(o,u,p.org_id,'finance:'||k,'pilot-v1',now()+interval '720 hours') RETURNING id INTO c;
  INSERT INTO finance_request(id,org_id,consent_id,kind,partner_ref,submitted_at,state,partner_id,amount_minor,purpose)
  VALUES(k,o,c,p.kind,'DEMO-'||k,now(),'submitted',p.id,(b->>'amount')::bigint,b->>'purpose');
 ELSIF op IN ('withdraw','review','close') THEN
  k:=(b->>'referral')::uuid;
  SELECT * INTO f FROM finance_request WHERE id=k AND partner_id IS NOT NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  IF op='withdraw' THEN
   IF f.org_id<>o OR NOT allowed(ARRAY['owner']) THEN RAISE EXCEPTION 'denied'; END IF;
   IF f.state NOT IN ('submitted','reviewing') THEN RAISE EXCEPTION 'stage'; END IF;
   UPDATE consent SET revoked_at=now() WHERE id=f.consent_id;
   UPDATE finance_request SET state='withdrawn' WHERE id=k;
  ELSE
   IF NOT EXISTS(SELECT FROM finance_access WHERE id=k AND person=u AND org_id=o) THEN RAISE EXCEPTION 'denied'; END IF;
   IF op='review' AND f.state='submitted' THEN
    UPDATE finance_request SET state='reviewing',reviewed_at=now() WHERE id=k;
   ELSIF op='close' AND f.state='reviewing' THEN
    UPDATE finance_request SET state='closed' WHERE id=k;
    UPDATE consent SET revoked_at=now() WHERE id=f.consent_id;
   ELSE RAISE EXCEPTION 'stage'; END IF;
  END IF;
 ELSIF op='simulate' THEN
  PERFORM FROM sale WHERE id=(b->>'sale')::uuid AND buyer_id=o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  SELECT * INTO s FROM finance_sales WHERE id=(b->>'sale')::uuid AND buyer_id=o;
  IF NOT FOUND OR s.amount<>(b->>'expected')::bigint THEN RAISE EXCEPTION 'sale changed'; END IF;
  IF scenario NOT IN ('match','mismatch','decline') THEN RAISE EXCEPTION 'denied'; END IF;
  outcome:=CASE scenario WHEN 'match' THEN 'matched' WHEN 'mismatch' THEN 'discrepancy' ELSE 'declined' END;
  k:=gen_random_uuid(); ref:='TEST-'||k; category:='payment';
  INSERT INTO payment(id,org_id,sale_id,merchant,provider,external_ref,attempt_key,amount_minor,currency,state)
  VALUES(k,s.org_id,s.id,'test-'||s.org_id,'ipay-simulation',ref,gen_random_uuid(),s.amount,'LSL',outcome);
  IF scenario<>'decline' THEN
   INSERT INTO reconciliation(org_id,payment_id,statement_ref,variance_minor)
   VALUES(s.org_id,k,ref,CASE WHEN scenario='match' THEN 0 ELSE 1 END);
  END IF;
 ELSIF op='reconcile' THEN
  k:=(b->>'payment')::uuid; category:='payment';
  IF NOT allowed(ARRAY['owner']) OR NOT EXISTS(SELECT FROM payment WHERE id=k AND org_id=o AND provider='ipay-simulation')
  THEN RAISE EXCEPTION 'denied'; END IF;
  UPDATE reconciliation SET reviewed_at=clock_timestamp() WHERE payment_id=k AND org_id=o AND reviewed_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'stage'; END IF;
 ELSE RAISE EXCEPTION 'denied';
 END IF;
 INSERT INTO finance_command VALUES(o,u,req,hash_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,category,k);
 RETURN k;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION finance_book(),finance_action(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
