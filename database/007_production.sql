SET LOCAL search_path=ifarm,public;
ALTER TABLE flock ADD COLUMN opening_count integer CHECK(opening_count>0),
 ADD COLUMN initial_layers integer CHECK(initial_layers BETWEEN 0 AND opening_count);
CREATE UNIQUE INDEX registered_group_name ON flock(site_id,lower(name)) WHERE opening_count IS NOT NULL;

CREATE TABLE production_run (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL REFERENCES organisation,
 site_id uuid NOT NULL, flock_id uuid, season_id uuid, harvest_id uuid, lot_id uuid UNIQUE,
 product_id uuid NOT NULL REFERENCES product, day date NOT NULL, batch text,
 gross numeric(18,4) NOT NULL CHECK(gross>=0 AND gross<'Infinity'::numeric),
 rejected numeric(18,4) NOT NULL CHECK(rejected BETWEEN 0 AND gross),
 usable numeric GENERATED ALWAYS AS (gross-rejected) STORED,
 closing_count integer CHECK(closing_count>=0), layers integer, deaths integer, feed_kg numeric(12,3),
 additions integer, departures integer, actor_id uuid NOT NULL REFERENCES account,
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(org_id,site_id) REFERENCES site(org_id,id),
 FOREIGN KEY(org_id,flock_id) REFERENCES flock(org_id,id),
 FOREIGN KEY(org_id,season_id) REFERENCES season(org_id,id),
 FOREIGN KEY(org_id,harvest_id) REFERENCES harvest(org_id,id),
 FOREIGN KEY(org_id,lot_id) REFERENCES lot(org_id,id),
 CHECK((lot_id IS NOT NULL)=(gross>rejected)),
 CHECK((flock_id IS NOT NULL AND season_id IS NULL AND harvest_id IS NULL AND batch IS NULL AND
 num_nonnulls(closing_count,layers,deaths,feed_kg,additions,departures)=6 AND layers BETWEEN 0 AND closing_count
 AND least(deaths,feed_kg,additions,departures)>=0) OR
 (flock_id IS NULL AND season_id IS NOT NULL AND harvest_id IS NOT NULL AND batch IS NOT NULL)),
 UNIQUE(flock_id,day)
);
CREATE UNIQUE INDEX harvest_batch_once ON production_run(season_id,lower(btrim(batch))) WHERE season_id IS NOT NULL;
CREATE INDEX ON production_run(org_id,site_id,day);
ALTER TABLE production_run ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER run_audit AFTER INSERT ON production_run FOR EACH ROW EXECUTE FUNCTION record_change();
CREATE TRIGGER run_locked BEFORE UPDATE OR DELETE ON production_run FOR EACH ROW EXECUTE FUNCTION immutable_event();

CREATE TABLE production_request (
 org_id uuid NOT NULL REFERENCES organisation, request_id uuid NOT NULL,
 actor_id uuid NOT NULL REFERENCES account, payload jsonb NOT NULL, result jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(org_id,request_id)
);
ALTER TABLE production_request ENABLE ROW LEVEL SECURITY;
CREATE FUNCTION can_record(s uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT EXISTS(SELECT FROM site WHERE id=s AND org_id=current_org()) AND
 (allowed(ARRAY['owner','manager']) OR (allowed(ARRAY['worker']) AND EXISTS(
 SELECT FROM site_assignment a JOIN membership m ON m.id=a.membership_id WHERE a.site_id=s AND m.account_id=actor()
 AND m.org_id=current_org() AND m.revoked_at IS NULL AND m.role_code='worker' AND (a.ends_at IS NULL OR a.ends_at>now()))))
$$;

-- Once sourced, block the generic positive entry path from topping up a measured batch.
CREATE FUNCTION protect_output() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF NEW.kind='direct_sale' AND (NOT EXISTS(SELECT FROM lot WHERE id=NEW.lot_id AND status='released' AND (expires_at IS NULL OR expires_at>now()))
 OR EXISTS(SELECT FROM restriction WHERE lot_id=NEW.lot_id AND cleared_at IS NULL))
 THEN RAISE EXCEPTION 'blocked lot'; END IF;
 IF NEW.kind IN ('opening','production') AND EXISTS(SELECT FROM production_run WHERE lot_id=NEW.lot_id)
 THEN RAISE EXCEPTION 'measured batch'; END IF;
 RETURN NEW;
END$$;
CREATE TRIGGER measured_stock BEFORE INSERT ON stock_event FOR EACH ROW EXECUTE FUNCTION protect_output();

CREATE FUNCTION produce(req uuid,b jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE
 o uuid:=current_org(); action text:=b->>'action'; s uuid:=(b->>'site')::uuid;
 d date:=(b->>'day')::date; current_day date:=(now() AT TIME ZONE 'Africa/Maseru')::date;
 prior production_request; g flock; cycle season; last_run production_run; item product; result jsonb;
 gross_in numeric:=(b->>'gross')::numeric; waste numeric:=(b->>'rejected')::numeric;
 dying int:=(b->>'deaths')::int; incoming int:=(b->>'additions')::int; outgoing int:=(b->>'departures')::int;
 layers_in int:=(b->>'layers')::int; feed numeric:=(b->>'feed_kg')::numeric; remaining int;
 lot_key uuid; harvest_key uuid; k uuid; lot_row lot; pickup_key uuid;
BEGIN
 IF NOT can_record(s) OR (action<>'daily' AND NOT allowed(ARRAY['owner','manager'])) THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,4));
 SELECT * INTO prior FROM production_request WHERE org_id=o AND request_id=req;
 IF FOUND THEN
  IF prior.actor_id<>actor() OR prior.payload<>b THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF d>current_day THEN RAISE EXCEPTION 'future day' USING ERRCODE='22023'; END IF;
 IF action='group' THEN
  INSERT INTO flock(org_id,site_id,name,species,started,opening_count,initial_layers)
  VALUES(o,s,b->>'name',b->>'species',d,(b->>'count')::integer,layers_in) RETURNING id INTO k;
 ELSIF action IN ('daily','harvest') THEN
  IF action='daily' THEN
   SELECT * INTO g FROM flock WHERE id=(b->>'group_id')::uuid AND org_id=o AND site_id=s AND opening_count IS NOT NULL FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
   SELECT * INTO last_run FROM production_run WHERE flock_id=g.id ORDER BY day DESC LIMIT 1;
   IF d<=last_run.day THEN RAISE EXCEPTION 'day already closed'; END IF;
   remaining:=coalesce(last_run.closing_count,g.opening_count)+incoming-outgoing-dying;
   IF d<g.started OR remaining<0 OR layers_in>remaining OR (g.species<>'chicken' AND layers_in<>0)
   THEN RAISE EXCEPTION 'invalid count or date' USING ERRCODE='22023'; END IF;
   SELECT * INTO STRICT item FROM product WHERE code=CASE g.species WHEN 'chicken' THEN 'EGG' WHEN 'cattle' THEN 'MILK' WHEN 'sheep' THEN 'WOOL' END;
   IF g.species='chicken' THEN
    INSERT INTO flock_day(org_id,flock_id,day,birds,layers,deaths,eggs,feed_kg,recorded_by)
    VALUES(o,g.id,d,remaining,layers_in,dying,gross_in,feed,actor());
   END IF;
  ELSE
   SELECT c.* INTO cycle FROM season c JOIN field f ON f.id=c.field_id
    WHERE c.id=(b->>'season')::uuid AND c.org_id=o AND f.site_id=s FOR UPDATE OF c;
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
   IF d<cycle.planted OR d>cycle.finished THEN RAISE EXCEPTION 'harvest date' USING ERRCODE='22023'; END IF;
   SELECT * INTO STRICT item FROM product WHERE id=cycle.product_id;
   INSERT INTO harvest(org_id,season_id,weighed_on,quantity,moisture_pct)
    VALUES(o,cycle.id,d,gross_in,(b->>'moisture')::numeric) RETURNING id INTO harvest_key;
  END IF;
  IF item.base_unit='each' AND (gross_in<>trunc(gross_in) OR waste<>trunc(waste)) THEN RAISE EXCEPTION 'whole units' USING ERRCODE='22023'; END IF;
  IF gross_in>waste THEN
   INSERT INTO lot(org_id,site_id,product_id,code,grade,harvest_id,flock_id,status)
   VALUES(o,s,item.id,item.code||'-'||d::text||'-'||left(req::text,8),b->>'grade',harvest_key,g.id,'pending') RETURNING id INTO lot_key;
   INSERT INTO stock_event(org_id,lot_id,event_key,actor_id,kind,delta,occurred_at)
    VALUES(o,lot_key,req,actor(),'production',gross_in-waste,d::timestamp AT TIME ZONE 'Africa/Maseru');
  END IF;
  INSERT INTO production_run(org_id,site_id,flock_id,season_id,harvest_id,lot_id,product_id,day,batch,gross,rejected,closing_count,layers,deaths,feed_kg,additions,departures,actor_id)
   VALUES(o,s,g.id,cycle.id,harvest_key,lot_key,item.id,d,b->>'batch',gross_in,waste,remaining,layers_in,dying,feed,incoming,outgoing,actor()) RETURNING id INTO k;
 ELSIF action='cash' THEN
  INSERT INTO cash_entry(org_id,farm_id,category,day,signed_minor,currency,source_key)
   SELECT o,farm_id,b->>'category',d,(b->>'amount_minor')::bigint*CASE WHEN b->>'direction'='expense' THEN -1 ELSE 1 END,'LSL',req
   FROM site WHERE id=s AND org_id=o RETURNING id INTO k;
 ELSIF action='publish' THEN
  SELECT * INTO lot_row FROM lot WHERE org_id=o AND site_id=s AND id=(b->>'lot')::uuid FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  IF lot_row.status<>'pending' OR NOT EXISTS(SELECT FROM production_run WHERE lot_id=lot_row.id)
   OR EXISTS(SELECT FROM restriction WHERE lot_id=lot_row.id AND cleared_at IS NULL)
   OR lot_row.expires_at<=now() OR (b->>'until')::timestamptz<=now() OR free_units(lot_row.id)<(b->>'size')::numeric
   OR EXISTS(SELECT FROM product WHERE id=lot_row.product_id AND base_unit='each' AND (b->>'size')::numeric<>trunc((b->>'size')::numeric))
   THEN RAISE EXCEPTION 'not eligible'; END IF;
  SELECT id INTO pickup_key FROM pickup WHERE site_id=s AND org_id=o ORDER BY created_at LIMIT 1;
  UPDATE lot SET status='released' WHERE id=lot_row.id;
  INSERT INTO offer(org_id,lot_id,pickup_id,pack_name,pack_size,price_minor,currency,valid_until)
   VALUES(o,lot_row.id,pickup_key,b->>'pack',(b->>'size')::numeric,(b->>'price_minor')::bigint,'LSL',(b->>'until')::timestamptz) RETURNING id INTO k;
 ELSE RAISE EXCEPTION 'unknown action';
 END IF;
 result:=jsonb_build_object('id',k,'lot',lot_key,'usable',gross_in-waste,'closing',remaining);
 INSERT INTO production_request(org_id,request_id,actor_id,payload,result) VALUES(o,req,actor(),b,result);
 RETURN result;
END$$;

CREATE FUNCTION production_report(s uuid,since_day date,through_day date) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); mgr boolean:=allowed(ARRAY['owner','manager']);
BEGIN
 IF NOT can_record(s) THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
 'groups',ARRAY(SELECT jsonb_build_object('id',g.id,'name',g.name,'species',g.species,'started',g.started,
 'count',coalesce(r.closing_count,g.opening_count),'layers',coalesce(r.layers,g.initial_layers),'last_day',r.day)
 FROM flock g LEFT JOIN LATERAL (SELECT * FROM production_run WHERE flock_id=g.id ORDER BY day DESC LIMIT 1) r ON true
 WHERE g.site_id=s AND g.org_id=o AND g.opening_count IS NOT NULL ORDER BY g.name),
 'seasons',ARRAY(SELECT jsonb_build_object('id',c.id,'field',f.name,'planted',c.planted,'variety',c.variety,'product',p.code,'unit',p.base_unit)
 FROM season c JOIN field f ON f.id=c.field_id JOIN product p ON p.id=c.product_id WHERE f.site_id=s AND f.org_id=o AND mgr ORDER BY c.planted DESC),
 'totals',ARRAY(SELECT jsonb_build_object('product',p.code,'unit',p.base_unit,'gross',sum(r.gross),'rejected',sum(r.rejected),'usable',sum(r.usable),
 'deaths',sum(r.deaths),'feed',sum(r.feed_kg))
 FROM production_run r JOIN product p ON p.id=r.product_id WHERE r.site_id=s AND r.org_id=o AND (mgr OR r.flock_id IS NOT NULL)
 AND r.day BETWEEN since_day AND through_day GROUP BY p.code,p.base_unit ORDER BY p.code),
 'runs',ARRAY(SELECT jsonb_build_object('id',r.id,'day',r.day,'source',coalesce(g.name,r.batch),'product',p.code,'unit',p.base_unit,
 'gross',r.gross,'rejected',r.rejected,'usable',r.usable,'closing',r.closing_count,'feed',r.feed_kg,'deaths',r.deaths,
 'lot',l.id,'code',l.code,'status',l.status,'free',CASE WHEN l.id IS NOT NULL THEN free_units(l.id) END)
 FROM production_run r JOIN product p ON p.id=r.product_id LEFT JOIN flock g ON g.id=r.flock_id LEFT JOIN lot l ON l.id=r.lot_id
 WHERE r.org_id=o AND r.site_id=s AND (mgr OR r.flock_id IS NOT NULL) AND r.day BETWEEN since_day AND through_day ORDER BY r.day DESC,r.created_at DESC LIMIT 100),
 'cash',CASE WHEN mgr THEN (SELECT jsonb_build_object('income',coalesce(sum(signed_minor) FILTER (WHERE signed_minor>0),0),
 'expenses',coalesce(-sum(signed_minor) FILTER (WHERE signed_minor<0),0),'net',coalesce(sum(signed_minor),0),
 'entries',ARRAY(SELECT jsonb_build_object('id',x.id,'day',x.day,'category',x.category,'minor',x.signed_minor) FROM cash_entry x
 WHERE x.farm_id=(SELECT farm_id FROM site WHERE id=s) AND x.org_id=o AND x.currency='LSL' AND x.day BETWEEN since_day AND through_day ORDER BY x.day DESC,x.created_at DESC LIMIT 30))
 FROM cash_entry WHERE org_id=o AND farm_id=(SELECT farm_id FROM site WHERE id=s) AND currency='LSL' AND day BETWEEN since_day AND through_day) END);
END$$;
CREATE FUNCTION production_sites() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name) ORDER BY name),'[]'::jsonb) FROM site WHERE org_id=current_org() AND can_record(id)
$$;
CREATE FUNCTION measured_lots() RETURNS TABLE(lot_key uuid,stage text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT l.id,l.status FROM production_run r JOIN lot l ON l.id=r.lot_id
 WHERE r.org_id=current_org() AND can_record(r.site_id)
$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION measured_lots(),produce(uuid,jsonb),production_report(uuid,date,date),production_sites() TO ifarm_runtime;
SET LOCAL search_path=public;
