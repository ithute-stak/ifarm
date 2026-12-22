SET LOCAL search_path=ifarm,public;
-- Retain the equipment identity and booking history when an owner adds asset details.
CREATE TABLE machine(
 resource_id uuid PRIMARY KEY,org_id uuid NOT NULL,tag label NOT NULL,
 acquired date NOT NULL,cost bigint NOT NULL CHECK(cost BETWEEN 1 AND 100000000000),
 residual bigint NOT NULL CHECK(residual BETWEEN 0 AND cost),
 life_months int NOT NULL CHECK(life_months BETWEEN 1 AND 600),
 service_due date NOT NULL CHECK(service_due>=acquired),down boolean NOT NULL DEFAULT false,
 revision integer NOT NULL DEFAULT 0,FOREIGN KEY(org_id,resource_id) REFERENCES resource(org_id,id)
);
CREATE UNIQUE INDEX machine_tag ON machine(org_id,lower(tag));
CREATE TABLE machine_event(
 id uuid PRIMARY KEY,resource_id uuid NOT NULL REFERENCES machine,
 sequence int NOT NULL,kind text NOT NULL CHECK(kind IN ('use','service','breakdown','repair')),
 day date NOT NULL,note label NOT NULL,minutes int NOT NULL CHECK(minutes BETWEEN 0 AND 1440),
 fuel_ml integer NOT NULL CHECK(fuel_ml BETWEEN 0 AND 10000000),next_due date,
 cash_id uuid UNIQUE REFERENCES cash_entry,UNIQUE(resource_id,sequence)
);
CREATE INDEX machine_calendar ON machine_event(resource_id,day);
CREATE TABLE machinery_request(
 org_id uuid REFERENCES organisation,person uuid REFERENCES account,request_id uuid,
 fingerprint text NOT NULL,result uuid NOT NULL,PRIMARY KEY(org_id,person,request_id)
);
-- Logistics already locks the resource before creating or changing a booking.
-- Retain its cancellation and return paths during downtime.
CREATE FUNCTION check_machine_booking() RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF NEW.state IN ('requested','accepted','active') AND EXISTS(
  SELECT FROM machine WHERE resource_id=NEW.resource_id AND down)
 THEN RAISE EXCEPTION 'out of service'; END IF;
 RETURN NEW;
END$$;
CREATE TRIGGER machine_availability BEFORE INSERT OR UPDATE OF state ON booking
 FOR EACH ROW EXECUTE FUNCTION check_machine_booking();

ALTER FUNCTION logistics_book() RENAME TO logistics_base_book;
REVOKE EXECUTE ON FUNCTION logistics_base_book() FROM ifarm_runtime;
CREATE FUNCTION logistics_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE data jsonb:=logistics_base_book();
BEGIN
 RETURN jsonb_set(data,'{resources}',coalesce((SELECT jsonb_agg(x.value ORDER BY x.ord)
 FROM jsonb_array_elements(data->'resources') WITH ORDINALITY x(value,ord)
 WHERE NOT EXISTS(SELECT FROM machine WHERE resource_id=(x.value->>'id')::uuid AND down)),'[]'::jsonb));
END$$;

CREATE FUNCTION machinery_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); today date:=(now() AT TIME ZONE 'Africa/Maseru')::date;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object('today',today,'owner',allowed(ARRAY['owner']),
 'sites',ARRAY(SELECT jsonb_build_object('id',s.id,'name',f.name||' · '||s.name)
 FROM site s JOIN farm f ON f.id=s.farm_id WHERE s.org_id=o ORDER BY f.name,s.name),
 'resources',ARRAY(SELECT jsonb_build_object('id',r.id,'name',r.name,'site',s.name,'listed',r.listed)
 FROM resource r JOIN site s ON s.id=r.site_id WHERE r.org_id=o AND r.kind='equipment'
 AND NOT EXISTS(SELECT FROM machine WHERE resource_id=r.id) ORDER BY r.name,r.created_at),
 'assets',ARRAY(SELECT jsonb_build_object('id',r.id,'name',r.name,'tag',a.tag,'farm',f.name,'site',s.name,
 'acquired',a.acquired,'cost',a.cost,'residual',a.residual,'life',a.life_months,'depreciation',v.loss,
 'value',a.cost-v.loss,'revision',a.revision,'down',a.down,'due',a.service_due,'listed',r.listed,'price',r.rate_minor,
 'open', (SELECT count(*) FROM booking WHERE resource_id=r.id AND state IN ('requested','accepted','active','returning')),
 'minutes',coalesce(t.minutes,0),'fuel',coalesce(t.fuel,0),'paid',coalesce(t.paid,0),'last',coalesce(t.last_day,a.acquired),
 'history',ARRAY(SELECT jsonb_build_object('id',h.id,'kind',h.kind,'day',h.day,'note',h.note,
 'minutes',h.minutes,'fuel',h.fuel_ml,'due',h.next_due,'paid',coalesce(-c.signed_minor,0))
 FROM machine_event h LEFT JOIN cash_entry c ON c.id=h.cash_id WHERE h.resource_id=r.id ORDER BY h.sequence DESC LIMIT 50))
 FROM machine a JOIN resource r ON r.id=a.resource_id JOIN site s ON s.id=r.site_id JOIN farm f ON f.id=s.farm_id
 CROSS JOIN LATERAL (SELECT sum(h.minutes) minutes,sum(h.fuel_ml) fuel,-sum(c.signed_minor) paid,max(h.day) last_day
 FROM machine_event h LEFT JOIN cash_entry c ON c.id=h.cash_id WHERE h.resource_id=r.id) t
 CROSS JOIN LATERAL (SELECT age(today,a.acquired) elapsed) d
 CROSS JOIN LATERAL (SELECT round((a.cost-a.residual)::numeric*
 least(a.life_months,12*extract(year FROM d.elapsed)+extract(month FROM d.elapsed))/a.life_months) loss) v
 WHERE a.org_id=o ORDER BY r.name,a.tag));
END$$;

CREATE FUNCTION machinery_save(req uuid,fingerprint_in text,b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org();u uuid:=actor();op text:=b->>'action';prior machinery_request;
 today date:=(now() AT TIME ZONE 'Africa/Maseru')::date;d date:=(b->>'day')::date;due date:=(b->>'due')::date;
 target uuid:=(b->>'resource')::uuid;k uuid;cash uuid;r resource;a machine;amount bigint:=coalesce((b->>'paid')::bigint,0);
 mins int:=coalesce((b->>'minutes')::int,0);fuel int:=coalesce((b->>'fuel')::int,0);
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 OR (op IN ('register','publish','repair') AND NOT allowed(ARRAY['owner'])) THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,18));
 SELECT * INTO prior FROM machinery_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>fingerprint_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF d>today THEN RAISE EXCEPTION 'machine dates'; END IF;
 IF op='register' AND target IS NULL THEN
  INSERT INTO resource(org_id,site_id,kind,name,rate_minor,rate_unit)
  SELECT o,id,'equipment',b->>'name',0,'hour' FROM site WHERE org_id=o AND id=(b->>'site')::uuid
  RETURNING id INTO target;
 END IF;
 SELECT * INTO r FROM resource WHERE id=target AND org_id=o AND kind='equipment' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 IF op='register' THEN
  INSERT INTO machine(resource_id,org_id,tag,acquired,cost,residual,life_months,service_due)
  VALUES(target,o,b->>'tag',d,(b->>'cost')::bigint,(b->>'residual')::bigint,(b->>'life')::int,due);
  k:=target;
 ELSE
  SELECT * INTO a FROM machine WHERE resource_id=target FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  IF a.revision IS DISTINCT FROM (b->>'revision')::int THEN RAISE EXCEPTION 'stale asset'; END IF;
  IF op='publish' THEN
   IF a.down OR r.listed THEN RAISE EXCEPTION 'stale asset'; END IF;
   UPDATE resource SET listed=true,rate_minor=(b->>'price')::bigint WHERE id=target;
   k:=target;
  ELSIF op IN ('use','service','breakdown','repair') THEN
   IF d<a.acquired OR EXISTS(SELECT FROM machine_event WHERE resource_id=target AND day>d)
    OR (op='service' AND (due IS NULL OR due<=d)) THEN RAISE EXCEPTION 'machine dates'; END IF;
   IF a.down<>(op='repair') THEN RAISE EXCEPTION 'machine state'; END IF;
   IF op='use' AND (mins<1 OR mins+(SELECT coalesce(sum(minutes),0) FROM machine_event WHERE resource_id=target AND day=d)>1440)
    THEN RAISE EXCEPTION 'machine hours'; END IF;
   k:=gen_random_uuid();
   IF amount<>0 THEN
    IF amount<0 OR b->'confirmed' IS DISTINCT FROM 'true'::jsonb OR op='breakdown' THEN RAISE EXCEPTION 'denied'; END IF;
    INSERT INTO cash_entry(org_id,farm_id,category,day,signed_minor,currency,source_key)
    SELECT o,farm_id,CASE op WHEN 'use' THEN 'Machinery operation' WHEN 'repair' THEN 'Machinery repair' ELSE 'Machinery service' END,
    d,-amount,'LSL',k FROM site WHERE id=r.site_id RETURNING id INTO cash;
   END IF;
   INSERT INTO machine_event VALUES(k,target,a.revision+1,op,d,b->>'note',mins,fuel,due,cash);
   UPDATE machine SET down=(op='breakdown'),service_due=coalesce(due,service_due) WHERE resource_id=target;
  ELSE RAISE EXCEPTION 'denied';
  END IF;
  UPDATE machine SET revision=revision+1 WHERE resource_id=target;
 END IF;
 INSERT INTO machinery_request VALUES(o,u,req,fingerprint_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,'machinery',k);
 RETURN k;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION logistics_book(),machinery_book(),machinery_save(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
