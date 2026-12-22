SET LOCAL search_path=ifarm,public;
-- The pilot operator enrols dedicated accounts after checking their role.
CREATE TABLE soil_provider(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), person uuid UNIQUE NOT NULL REFERENCES login_profile,
 role text NOT NULL CHECK(role IN ('lab','adviser')), title label NOT NULL UNIQUE,
 valid_to date NOT NULL, evidence label NOT NULL, disabled_at timestamptz
);
CREATE VIEW soil_directory AS
 SELECT p.id,p.person,p.role,p.title,l.home AS org_id FROM soil_provider p
 JOIN login_profile l ON l.person=p.person JOIN account a ON a.id=p.person
 JOIN organisation o ON o.id=l.home
 WHERE p.disabled_at IS NULL AND p.valid_to>=(clock_timestamp() AT TIME ZONE 'Africa/Maseru')::date
 AND o.active AND a.enabled AND EXISTS(SELECT FROM membership m WHERE m.org_id=l.home
 AND m.account_id=p.person AND m.revoked_at IS NULL AND m.role_code IN ('owner','buyer'));

CREATE TABLE soil_ticket(
 sample_id uuid PRIMARY KEY REFERENCES sample, lab uuid NOT NULL REFERENCES soil_provider,
 adviser uuid NOT NULL REFERENCES soil_provider, advice_consent uuid UNIQUE NOT NULL REFERENCES consent,
 received_at timestamptz, field_revision bigint NOT NULL, CHECK(lab<>adviser)
);
CREATE INDEX ON soil_ticket(lab);
CREATE INDEX ON soil_ticket(adviser);
CREATE TABLE soil_request(
 org_id uuid REFERENCES organisation, person uuid REFERENCES account, request_id uuid,
 fingerprint text NOT NULL, result uuid NOT NULL, PRIMARY KEY(org_id,person,request_id)
);
CREATE VIEW soil_access AS
 SELECT s.id,t.lab,t.adviser,t.received_at,t.field_revision,t.advice_consent,c.expires_at,c.revoked_at,
 (c.revoked_at IS NULL AND ac.revoked_at IS NULL AND least(c.expires_at,ac.expires_at)>clock_timestamp()
 AND c.org_id=s.org_id AND ac.org_id=s.org_id AND c.recipient_id=s.lab_id
 AND c.purpose='soil:'||s.id::text AND ac.purpose='advice:'||s.id::text
 AND EXISTS(SELECT FROM soil_directory p WHERE p.id=t.lab AND p.org_id=s.lab_id AND p.role='lab')
 AND EXISTS(SELECT FROM soil_directory p WHERE p.id=t.adviser AND p.org_id=ac.recipient_id AND p.role='adviser')
 AND EXISTS(SELECT FROM organisation WHERE id=s.org_id AND active)) AS active
 FROM soil_ticket t JOIN sample s ON t.sample_id=s.id JOIN consent c ON c.id=s.consent_id
 JOIN consent ac ON ac.id=t.advice_consent;

CREATE FUNCTION soil_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); is_owner boolean:=allowed(ARRAY['owner']);
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
 'today',(now() AT TIME ZONE 'Africa/Maseru')::date,'owner',is_owner,
 'role',(SELECT role FROM soil_directory WHERE person=u AND org_id=o),
 'fields',ARRAY(SELECT jsonb_build_object('id',f.id,'name',f.name,'site',t.name,'revision',f.revision)
 FROM field f JOIN site t ON t.id=f.site_id WHERE is_owner AND f.org_id=o ORDER BY f.name),
 'providers',ARRAY(SELECT jsonb_build_object('id',id,'role',role,'name',title)
 FROM soil_directory WHERE is_owner AND org_id<>o AND person<>u ORDER BY title),
 'cases',ARRAY(
 SELECT jsonb_build_object('id',s.id,'reference',s.reference,'collected',s.collected_at,'received',x.received_at,
 'view',CASE WHEN s.org_id=o THEN 'farm' WHEN l.person=u THEN 'lab' ELSE 'adviser' END,
 'active',x.active,'expires',x.expires_at,'withdrawn',x.revoked_at IS NOT NULL,
 'field',CASE WHEN s.org_id=o THEN f.name END,'revision',CASE WHEN s.org_id=o THEN x.field_revision END,
 'lab',l.title,'adviser',v.title,
 'reports',ARRAY(SELECT jsonb_build_object('version',r.version,'method',r.method,'day',r.reported_on,
 'values',(SELECT jsonb_object_agg(metric,value) FROM measurement WHERE lab_report_id=r.id),
 'advice',CASE WHEN s.org_id=o OR v.person=u THEN
 (SELECT jsonb_build_object('text',a.summary,'review',a.review_on,'superseded',a.withdrawn_at IS NOT NULL)
 FROM advice a WHERE a.lab_report_id=r.id ORDER BY a.created_at DESC LIMIT 1) END)
 FROM lab_report r WHERE r.sample_id=s.id ORDER BY r.version DESC))
 FROM soil_access x JOIN sample s ON s.id=x.id JOIN field f ON f.id=s.field_id
 JOIN soil_provider l ON l.id=x.lab JOIN soil_provider v ON v.id=x.adviser
 WHERE (is_owner AND s.org_id=o) OR (x.active AND EXISTS(SELECT FROM soil_directory p
 WHERE p.person=u AND p.org_id=o AND (p.id=x.lab OR (p.id=x.adviser AND EXISTS(SELECT FROM lab_report WHERE sample_id=s.id)))))
 ORDER BY s.created_at DESC));
END$$;

CREATE FUNCTION soil_action(req uuid,hash_in text,b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); op text:=b->>'action'; prior soil_request;
 today date:=(now() AT TIME ZONE 'Africa/Maseru')::date; expiry timestamptz:=now()+interval '720 hours';
 k uuid:=(b->>'sample')::uuid; l soil_directory; v soil_directory; c uuid; ac uuid;
 s sample; x soil_access; last_report lab_report; doc uuid; rid uuid; rev bigint;
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,9));
 SELECT * INTO prior FROM soil_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op='request' THEN
  PERFORM field_access((b->>'field')::uuid,true);
  SELECT revision INTO STRICT rev FROM field WHERE id=(b->>'field')::uuid FOR SHARE;
  IF rev IS DISTINCT FROM (b->>'revision')::bigint THEN RAISE EXCEPTION 'stale field'; END IF;
  SELECT * INTO l FROM soil_directory WHERE id=(b->>'lab')::uuid AND role='lab' AND org_id<>o AND person<>u;
  SELECT * INTO v FROM soil_directory WHERE id=(b->>'adviser')::uuid AND role='adviser' AND org_id<>o AND person<>u;
  IF l.id IS NULL OR v.id IS NULL OR l.org_id=v.org_id OR (b->>'consent')::boolean IS DISTINCT FROM TRUE
  THEN RAISE EXCEPTION 'denied'; END IF;
  k:=gen_random_uuid();
  INSERT INTO consent(org_id,account_id,recipient_id,purpose,policy_version,expires_at)
  VALUES(o,u,l.org_id,'soil:'||k,'soil-v1',expiry) RETURNING id INTO c;
  INSERT INTO consent(org_id,account_id,recipient_id,purpose,policy_version,expires_at)
  VALUES(o,u,v.org_id,'advice:'||k,'soil-v1',expiry) RETURNING id INTO ac;
  INSERT INTO sample(id,org_id,field_id,reference,lab_id,consent_id,kind)
  VALUES(k,o,(b->>'field')::uuid,'LS-'||upper(replace(k::text,'-','')),l.org_id,c,'soil');
  INSERT INTO soil_ticket(sample_id,lab,adviser,advice_consent,field_revision) VALUES(k,l.id,v.id,ac,rev);
 ELSE
  SELECT * INTO s FROM sample WHERE id=k FOR UPDATE;
  SELECT * INTO x FROM soil_access WHERE id=k;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  IF op IN ('collect','withdraw') THEN
   IF s.org_id<>o OR NOT allowed(ARRAY['owner']) THEN RAISE EXCEPTION 'denied'; END IF;
   IF op='withdraw' THEN
    UPDATE consent SET revoked_at=now() WHERE id IN(s.consent_id,x.advice_consent) AND revoked_at IS NULL;
   ELSE
    IF NOT x.active OR s.collected_at IS NOT NULL THEN RAISE EXCEPTION 'invalid stage'; END IF;
    UPDATE sample SET collected_at=clock_timestamp() WHERE id=k;
   END IF;
  ELSE
   IF NOT x.active OR NOT EXISTS(SELECT FROM soil_directory p WHERE p.person=u AND p.org_id=o
    AND p.id=CASE WHEN op='advise' THEN x.adviser ELSE x.lab END) THEN RAISE EXCEPTION 'denied'; END IF;
   IF s.collected_at IS NULL THEN RAISE EXCEPTION 'invalid stage'; END IF;
   IF op='receive' THEN
    IF x.received_at IS NOT NULL THEN RAISE EXCEPTION 'invalid stage'; END IF;
    UPDATE soil_ticket SET received_at=clock_timestamp() WHERE sample_id=k;
   ELSIF op IN ('report','advise') THEN
    SELECT * INTO last_report FROM lab_report WHERE sample_id=k ORDER BY version DESC LIMIT 1;
    IF x.received_at IS NULL OR coalesce(last_report.version,0) IS DISTINCT FROM (b->>'version')::int
    THEN RAISE EXCEPTION 'invalid stage'; END IF;
    IF op='report' THEN
     INSERT INTO document(org_id,object_key,sha256,media_type,uploaded_by)
     VALUES(s.org_id,'soil-pilot/'||gen_random_uuid(),encode(sha256(convert_to(b::text,'UTF8')),'hex'),'application/json',u)
     RETURNING id INTO doc;
     INSERT INTO lab_report(org_id,sample_id,version,method,reported_on,document_id)
     VALUES(s.org_id,k,coalesce(last_report.version,0)+1,b->>'method',today,doc) RETURNING id INTO rid;
     INSERT INTO measurement(org_id,lab_report_id,metric,value,unit)
     SELECT s.org_id,rid,m,(b->>m)::numeric,unit_name FROM (VALUES('ph','pH'),('organic_matter','%'),('conductivity','dS/m')) AS metrics(m,unit_name)
     WHERE b->>m IS NOT NULL;
     UPDATE advice SET withdrawn_at=now() WHERE lab_report_id=last_report.id AND withdrawn_at IS NULL;
    ELSE
     IF last_report.id IS NULL OR EXISTS(SELECT FROM advice WHERE lab_report_id=last_report.id) THEN RAISE EXCEPTION 'invalid stage'; END IF;
     IF (b->>'review')::date<today THEN RAISE EXCEPTION 'past review' USING ERRCODE='22023'; END IF;
     INSERT INTO advice(org_id,lab_report_id,reviewer_id,summary,review_on)
     VALUES(s.org_id,last_report.id,u,b->>'summary',(b->>'review')::date);
    END IF;
   ELSE RAISE EXCEPTION 'denied';
   END IF;
  END IF;
 END IF;
 INSERT INTO soil_request VALUES(o,u,req,hash_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,'soil_sample',k);
 RETURN k;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION soil_book(),soil_action(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
