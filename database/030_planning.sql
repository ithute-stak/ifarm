SET LOCAL search_path=ifarm,public;

CREATE TABLE production_scenario (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL REFERENCES organisation,
 site_id uuid NOT NULL,
 person uuid NOT NULL REFERENCES account,
 request_id uuid NOT NULL,
 inputs jsonb NOT NULL,
 projection jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(org_id,site_id) REFERENCES site(org_id,id),
 UNIQUE(org_id,person,request_id)
);
CREATE INDEX scenario_recent ON production_scenario(org_id,created_at DESC);
ALTER TABLE production_scenario ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER scenario_audit AFTER INSERT ON production_scenario FOR EACH ROW EXECUTE FUNCTION record_change();

CREATE FUNCTION planning_book() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); today date:=(now() AT TIME ZONE 'Africa/Maseru')::date;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
  'sites',ARRAY(SELECT jsonb_build_object('id',s.id,'name',s.name) FROM site s WHERE s.org_id=o ORDER BY s.name,s.id),
  'through',today,
  'recent',ARRAY(SELECT jsonb_build_object('site',r.site_id,'code',p.code,'usable',sum(r.usable),
    'days',count(DISTINCT r.day)) FROM production_run r JOIN product p ON p.id=r.product_id
    WHERE r.org_id=o AND r.day BETWEEN today-27 AND today GROUP BY r.site_id,p.code),
  'plans',ARRAY(SELECT jsonb_build_object('id',s.id,'inputs',s.inputs,'result',s.projection,'saved',s.created_at)
    FROM production_scenario s WHERE s.org_id=o ORDER BY s.created_at DESC,s.id LIMIT 50));
END$$;

CREATE FUNCTION planning_save(req uuid,b jsonb,result jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); k uuid; prior production_scenario;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 OR NOT EXISTS(SELECT FROM site WHERE org_id=o AND id=(b->>'site')::uuid)
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,29));
 SELECT * INTO prior FROM production_scenario WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.inputs<>b THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.id;
 END IF;
 INSERT INTO production_scenario(org_id,site_id,person,request_id,inputs,projection)
 VALUES(o,(b->>'site')::uuid,u,req,b,result) RETURNING id INTO k;
 RETURN k;
END$$;
REVOKE EXECUTE ON FUNCTION planning_book(),planning_save(uuid,jsonb,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION planning_book(),planning_save(uuid,jsonb,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
