SET LOCAL search_path=ifarm,public;
-- Example thresholds are configurable pilot settings, never official warnings.
CREATE TABLE weather_policy (
 site_id uuid PRIMARY KEY REFERENCES site, revision integer NOT NULL DEFAULT 0,
 cold numeric NOT NULL DEFAULT 0, heat numeric NOT NULL DEFAULT 35,
 wet numeric NOT NULL DEFAULT 25, wind numeric NOT NULL DEFAULT 50,
 changed integer NOT NULL DEFAULT 0, fetched_at timestamptz,
 CHECK(cold<heat AND wet>0 AND wind>0)
);
CREATE TABLE weather_day (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), site_id uuid NOT NULL REFERENCES site,
 day date NOT NULL, low numeric NOT NULL, high numeric NOT NULL,
 precipitation numeric NOT NULL, wind numeric NOT NULL, source text NOT NULL,
 saved_at timestamptz NOT NULL DEFAULT clock_timestamp(), author uuid NOT NULL REFERENCES account,
 CHECK(low<=high AND precipitation>=0 AND wind>=0)
);
CREATE INDEX weather_latest ON weather_day(site_id,day,saved_at DESC);
CREATE TABLE weather_seen (
 forecast_id uuid REFERENCES weather_day, person uuid REFERENCES account,
 policy_version integer, seen_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(forecast_id,person,policy_version)
);
CREATE VIEW weather_current AS
 SELECT DISTINCT ON (site_id,day) * FROM weather_day ORDER BY site_id,day,saved_at DESC,id;

CREATE FUNCTION weather_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); today date:=(now() AT TIME ZONE 'Africa/Maseru')::date;
BEGIN
 IF NOT allowed(ARRAY['owner','manager','worker']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object('today',today,'owner',allowed(ARRAY['owner']),'edit',allowed(ARRAY['owner','manager']),
 'sites',ARRAY(SELECT jsonb_build_object('id',s.id,'name',s.name,'revision',coalesce(p.revision,0),
 'limits',jsonb_build_object('cold',coalesce(p.cold,0),'heat',coalesce(p.heat,35),'wet',coalesce(p.wet,25),'wind',coalesce(p.wind,50)),
 'days',ARRAY(SELECT jsonb_build_object('id',w.id,'day',w.day,'source',w.source,'saved',w.saved_at,
 'low',w.low,'high',w.high,'precipitation',w.precipitation,'wind',w.wind,
 'stale',w.saved_at<=now()-interval '24 hours',
 'alerts',array_remove(ARRAY[
 CASE WHEN w.low<=coalesce(p.cold,0) THEN 'Low temperature' END,
 CASE WHEN w.high>=coalesce(p.heat,35) THEN 'High temperature' END,
 CASE WHEN w.precipitation>=coalesce(p.wet,25) THEN 'Precipitation' END,
 CASE WHEN w.wind>=coalesce(p.wind,50) THEN 'Wind' END],NULL),
 'seen',EXISTS(SELECT FROM weather_seen a WHERE a.forecast_id=w.id AND a.person=u AND a.policy_version=coalesce(p.changed,0)))
 FROM weather_current w WHERE w.site_id=s.id AND w.day BETWEEN today AND today+6 ORDER BY w.day),
 'harvests',ARRAY(SELECT jsonb_build_object('field',f.name,'crop',pr.name,'start',x.available_from,'end',x.available_to)
 FROM season c JOIN field f ON f.id=c.field_id JOIN product pr ON pr.id=c.product_id
 JOIN LATERAL (SELECT * FROM forecast WHERE season_id=c.id ORDER BY created_at DESC,id LIMIT 1) x ON true
 WHERE f.site_id=s.id AND c.org_id=o AND c.finished IS NULL AND x.available_from<=today+6 AND x.available_to>=today
 AND NOT EXISTS(SELECT FROM production_run WHERE season_id=c.id) ORDER BY x.available_from))
 FROM site s LEFT JOIN weather_policy p ON p.site_id=s.id WHERE s.org_id=o AND can_record(s.id) ORDER BY s.name,s.id));
END$$;

-- Called only by the owner-initiated provider refresh. Never part of the web response.
CREATE FUNCTION weather_point(k uuid,rev integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,public,pg_temp AS $$
DECLARE point_data jsonb; p weather_policy;
BEGIN
 IF NOT allowed(ARRAY['owner']) OR NOT can_record(k) THEN RAISE EXCEPTION 'denied'; END IF;
 INSERT INTO weather_policy(site_id) VALUES(k) ON CONFLICT DO NOTHING;
 SELECT * INTO STRICT p FROM weather_policy WHERE site_id=k FOR UPDATE;
 IF p.revision<>rev THEN RAISE EXCEPTION 'stale forecast'; END IF;
 IF p.fetched_at>now()-interval '30 minutes' THEN RAISE EXCEPTION 'recent forecast'; END IF;
 SELECT jsonb_build_object('latitude',round(ST_Y(position::geometry)::numeric,1),
 'longitude',round(ST_X(position::geometry)::numeric,1)) INTO point_data FROM site WHERE id=k;
 RETURN point_data;
END$$;

CREATE FUNCTION weather_save(k uuid,rev integer,op text,b jsonb) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE p weather_policy; v jsonb; d date; u uuid:=actor(); today date:=(clock_timestamp() AT TIME ZONE 'Africa/Maseru')::date;
 src text; w weather_current;
BEGIN
 IF NOT can_record(k) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u) THEN RAISE EXCEPTION 'denied'; END IF;
 INSERT INTO weather_policy(site_id) VALUES(k) ON CONFLICT DO NOTHING;
 SELECT * INTO STRICT p FROM weather_policy WHERE site_id=k FOR UPDATE;
 IF p.revision<>rev THEN RAISE EXCEPTION 'stale forecast'; END IF;
 IF op='seen' THEN
  SELECT * INTO w FROM weather_current WHERE id=(b->>'forecast')::uuid AND site_id=k AND day BETWEEN today AND today+6;
  IF NOT FOUND OR w.saved_at<=now()-interval '24 hours' OR
    (w.low>p.cold AND w.high<p.heat AND w.precipitation<p.wet AND w.wind<p.wind)
  THEN RAISE EXCEPTION 'stale forecast'; END IF;
  INSERT INTO weather_seen VALUES(w.id,u,p.changed,now()) ON CONFLICT DO NOTHING;
  RETURN rev;
 END IF;
 IF NOT allowed(ARRAY['owner','manager']) THEN RAISE EXCEPTION 'denied'; END IF;
 IF op='limits' THEN
  UPDATE weather_policy SET cold=(b->>'cold')::numeric,heat=(b->>'heat')::numeric,wet=(b->>'wet')::numeric,
   wind=(b->>'wind')::numeric,changed=changed+1 WHERE site_id=k;
 ELSIF op IN ('manual','refresh') THEN
  IF op='refresh' THEN
   IF NOT allowed(ARRAY['owner']) THEN RAISE EXCEPTION 'denied'; END IF;
   IF jsonb_array_length(b->'days')<>7 THEN RAISE EXCEPTION 'bad window' USING ERRCODE='22023'; END IF;
   UPDATE weather_policy SET fetched_at=clock_timestamp() WHERE site_id=k;
   src:='Open-Meteo';
  ELSE src:='Manual'; END IF;
  FOR v IN SELECT value FROM jsonb_array_elements(b->'days') LOOP
   d:=(v->>'day')::date;
   IF d NOT BETWEEN today AND today+6 THEN RAISE EXCEPTION 'bad window' USING ERRCODE='22023'; END IF;
   INSERT INTO weather_day(site_id,day,low,high,precipitation,wind,source,author)
   VALUES(k,d,(v->>'low')::numeric,(v->>'high')::numeric,(v->>'precipitation')::numeric,(v->>'wind')::numeric,src,u);
   INSERT INTO weather(org_id,site_id,source,observed_at,metric,value,unit)
   SELECT current_org(),k,src,d::timestamp AT TIME ZONE 'Africa/Maseru',m,(v->>m)::numeric,unit_name
   FROM (VALUES('low','°C'),('high','°C'),('precipitation','mm'),('wind','km/h')) AS metrics(m,unit_name);
  END LOOP;
 ELSE RAISE EXCEPTION 'denied';
 END IF;
 UPDATE weather_policy SET revision=revision+1 WHERE site_id=k;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(current_org(),u,op,'weather',k);
 RETURN rev+1;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION weather_book(),weather_point(uuid,integer),weather_save(uuid,integer,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
