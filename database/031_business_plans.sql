SET LOCAL search_path=ifarm,public;

CREATE TABLE business_plan (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL REFERENCES organisation,
 person uuid NOT NULL REFERENCES account,
 request_id uuid NOT NULL,
 scenario uuid NOT NULL REFERENCES production_scenario,
 inputs jsonb NOT NULL,
 snapshot jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(org_id,person,request_id)
);
ALTER TABLE business_plan ENABLE ROW LEVEL SECURITY;
CREATE INDEX business_recent ON business_plan(org_id,created_at DESC);
CREATE TRIGGER business_audit AFTER INSERT ON business_plan FOR EACH ROW EXECUTE FUNCTION record_change();

CREATE FUNCTION business_list() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN to_jsonb(ARRAY(SELECT b.snapshot FROM business_plan b WHERE b.org_id=current_org()
   ORDER BY b.created_at DESC,b.id LIMIT 50));
END$$;

CREATE FUNCTION business_save(req uuid,b jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); prior business_plan; s production_scenario;
 today date:=(now() AT TIME ZONE 'Africa/Maseru')::date; doc jsonb; k uuid:=gen_random_uuid();
 gap bigint;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,30));
 SELECT * INTO prior FROM business_plan WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
   IF prior.inputs<>b THEN RAISE EXCEPTION 'key conflict'; END IF;
   RETURN prior.snapshot;
 END IF;
 SELECT * INTO s FROM production_scenario WHERE org_id=o AND id=(b->>'scenario')::uuid;
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 gap:=(s.projection->>'cost')::bigint-(b->>'contribution')::bigint;
 IF gap IS NULL OR gap<0 OR (b->>'contribution')::bigint<0 THEN RAISE EXCEPTION 'invalid contribution'; END IF;
 SELECT jsonb_build_object('id',k,'date',today,'farm',f.name,'site',t.name,'proposal',b,
   'inputs',s.inputs,'result',s.projection,'requested',gap,'start',today-27,
   'recorded_days',count(DISTINCT r.day),'usable',sum(r.usable))
 INTO doc FROM organisation f JOIN site t ON t.org_id=f.id
 JOIN product p ON p.code=s.inputs->>'code'
 LEFT JOIN production_run r ON r.org_id=f.id AND r.site_id=t.id AND r.product_id=p.id
   AND r.day BETWEEN today-27 AND today
 WHERE f.id=o AND t.id=s.site_id GROUP BY f.name,t.name;
 INSERT INTO business_plan(id,org_id,person,request_id,scenario,inputs,snapshot)
 VALUES(k,o,u,req,s.id,b,doc);
 RETURN doc;
END$$;
REVOKE EXECUTE ON FUNCTION business_list(),business_save(uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION business_list(),business_save(uuid,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
