SET LOCAL search_path=ifarm,public;
ALTER TABLE resource ADD COLUMN listed boolean NOT NULL DEFAULT false;
CREATE UNIQUE INDEX listed_name ON resource(org_id,lower(name)) WHERE listed;
ALTER TABLE booking ADD COLUMN quote_minor money_minor,
 ADD COLUMN sale_id uuid REFERENCES sale, ADD COLUMN destination uuid REFERENCES district,
 ADD COLUMN started_at timestamptz, ADD COLUMN finished_at timestamptz;
CREATE UNIQUE INDEX one_carrier ON booking(sale_id) WHERE sale_id IS NOT NULL AND state<>'cancelled';
CREATE INDEX resource_calendar ON booking(resource_id,starts_at,ends_at);
ALTER TABLE shipment ADD COLUMN booking_id uuid UNIQUE REFERENCES booking;
CREATE TABLE logistics_request(
 org_id uuid REFERENCES organisation, person uuid REFERENCES account, request_id uuid,
 fingerprint text NOT NULL, result uuid NOT NULL, PRIMARY KEY(org_id,person,request_id)
);

-- Releasing a sale before pickup must also release its vehicle.
CREATE FUNCTION cancel_transport() RETURNS trigger LANGUAGE plpgsql
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 UPDATE booking SET state='cancelled' WHERE sale_id=NEW.id AND state IN ('requested','accepted');
 RETURN NEW;
END$$;
CREATE TRIGGER release_transport AFTER UPDATE OF state ON sale FOR EACH ROW
 WHEN (NEW.state IN ('cancelled','disputed','expired')) EXECUTE FUNCTION cancel_transport();

CREATE VIEW transport_load AS
 SELECT s.id,s.buyer_id,s.org_id,s.state,sum(l.packs) AS packs,
 string_agg(p.name::text,', ' ORDER BY l.id) AS product,min(t.area_name::text) AS pickup
 FROM sale s JOIN sale_line l ON l.sale_id=s.id JOIN offer f ON f.id=l.offer_id
 JOIN pickup t ON t.id=f.pickup_id JOIN lot b ON b.id=l.lot_id JOIN product p ON p.id=b.product_id
 GROUP BY s.id HAVING count(DISTINCT f.pickup_id)=1;

CREATE FUNCTION logistics_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org();
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
 'resources',ARRAY(SELECT jsonb_build_object('id',r.id,'name',r.name,'kind',r.kind,'price',r.rate_minor,
 'district',d.name,'capacity',r.capacity,'mine',r.org_id=o,
 'busy',ARRAY(SELECT jsonb_build_object('start',b.starts_at,'end',b.ends_at) FROM booking b
 WHERE b.resource_id=r.id AND b.state IN ('accepted','active','returning') AND b.ends_at>now() ORDER BY b.starts_at))
 FROM resource r JOIN organisation provider ON provider.id=r.org_id JOIN site t ON t.id=r.site_id
 JOIN farm f ON f.id=t.farm_id JOIN district d ON d.id=f.district_id
 WHERE r.listed AND provider.active ORDER BY r.name,r.id),
 'sales',ARRAY(SELECT jsonb_build_object('id',l.id,'pickup',l.pickup,'packs',l.packs,'product',l.product)
 FROM transport_load l WHERE l.buyer_id=o AND l.state='confirmed'
 AND NOT EXISTS(SELECT FROM booking b WHERE b.sale_id=l.id AND b.state<>'cancelled')),
 'bookings',ARRAY(SELECT jsonb_build_object('id',b.id,'provider',b.org_id=o,'name',r.name,'kind',r.kind,
 'state',b.state,'start',b.starts_at,'end',b.ends_at,'quote',b.quote_minor,
 'pickup',l.pickup,'packs',l.packs,'product',l.product,'destination',d.name,
 'sale',CASE WHEN b.customer_id=o THEN l.id END,'collected',l.state='collected',
 'reference',s.tracking_ref,'started',b.started_at,'finished',b.finished_at)
 FROM booking b JOIN resource r ON r.id=b.resource_id LEFT JOIN transport_load l ON l.id=b.sale_id
 LEFT JOIN district d ON d.id=b.destination LEFT JOIN shipment s ON s.booking_id=b.id
 WHERE b.quote_minor IS NOT NULL AND o IN (b.org_id,b.customer_id) ORDER BY b.created_at DESC));
END$$;

CREATE FUNCTION logistics_action(req uuid,hash_in text,b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); op text:=b->>'action'; prior logistics_request;
 k uuid; r resource; job booking; sid uuid:=(b->>'sale')::uuid; load_row transport_load;
 first_time timestamptz:=(b->>'start')::timestamptz; last_time timestamptz:=(b->>'end')::timestamptz;
 target uuid; fee bigint; entity_name text:='booking'; instant timestamptz;
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,11));
 SELECT * INTO prior FROM logistics_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op='list' THEN
  IF NOT allowed(ARRAY['owner']) OR NOT EXISTS(SELECT FROM site WHERE id=(b->>'site')::uuid AND org_id=o)
  THEN RAISE EXCEPTION 'denied'; END IF;
  INSERT INTO resource(org_id,site_id,kind,name,rate_minor,rate_unit,capacity,capacity_unit,listed)
  VALUES(o,(b->>'site')::uuid,b->>'kind',b->>'name',(b->>'price')::bigint,'hour',(b->>'capacity')::integer,
   CASE WHEN b->>'kind'='vehicle' THEN 'packs' END,true) RETURNING id INTO k;
  entity_name:='resource';
 ELSE
  -- All paths take locks in sale, resource, booking order. Calendar checks
  -- run after the resource lock so parallel acceptances see the winner.
  IF op IN ('book','unlist') THEN
   target:=(b->>'resource')::uuid;
  ELSE
   k:=(b->>'booking')::uuid;
   SELECT resource_id,sale_id INTO target,sid FROM booking WHERE id=k AND quote_minor IS NOT NULL AND o IN(org_id,customer_id);
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  END IF;
  IF sid IS NOT NULL THEN
   PERFORM FROM sale WHERE id=sid FOR UPDATE;
   SELECT * INTO load_row FROM transport_load WHERE id=sid;
  END IF;
  SELECT * INTO r FROM resource WHERE id=target AND listed FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  instant:=clock_timestamp();
  IF op='unlist' THEN
   IF r.org_id<>o THEN RAISE EXCEPTION 'denied'; END IF;
   IF EXISTS(SELECT FROM booking WHERE resource_id=r.id AND state IN ('requested','accepted','active','returning'))
   THEN RAISE EXCEPTION 'open bookings'; END IF;
   k:=r.id; entity_name:='resource';
   UPDATE resource SET listed=false WHERE id=k;
  ELSIF op='book' THEN
   IF r.org_id=o OR NOT EXISTS(SELECT FROM organisation WHERE id=r.org_id AND active) THEN RAISE EXCEPTION 'denied'; END IF;
   IF first_time<=instant OR last_time<=first_time OR last_time-first_time>interval '720 hours'
   THEN RAISE EXCEPTION 'invalid window' USING ERRCODE='22023'; END IF;
   IF r.rate_minor<>(b->>'price')::bigint THEN RAISE EXCEPTION 'price changed'; END IF;
   IF r.kind='vehicle' THEN
    IF load_row.buyer_id IS DISTINCT FROM o OR load_row.state<>'confirmed' THEN RAISE EXCEPTION 'denied'; END IF;
    IF load_row.packs>r.capacity THEN RAISE EXCEPTION 'capacity exceeded' USING ERRCODE='22023'; END IF;
    SELECT id INTO target FROM district WHERE name=b->>'district' AND country='LS';
    IF NOT FOUND THEN RAISE EXCEPTION 'invalid district' USING ERRCODE='22023'; END IF;
   ELSE
    IF sid IS NOT NULL OR b->>'district' IS NOT NULL THEN RAISE EXCEPTION 'denied'; END IF;
    target:=NULL;
   END IF;
   IF EXISTS(SELECT FROM booking WHERE resource_id=r.id AND state IN ('accepted','active','returning')
    AND starts_at<last_time AND ends_at>first_time) THEN RAISE EXCEPTION 'busy'; END IF;
   fee:=r.rate_minor*ceil(extract(epoch FROM last_time-first_time)/3600)::bigint;
   INSERT INTO booking(org_id,resource_id,customer_id,starts_at,ends_at,state,quote_minor,sale_id,destination)
   VALUES(r.org_id,r.id,o,first_time,last_time,'requested',fee,sid,target) RETURNING id INTO k;
  ELSE
   SELECT * INTO STRICT job FROM booking WHERE id=k FOR UPDATE;
   IF op='cancel' AND job.state IN ('requested','accepted') THEN
    UPDATE booking SET state='cancelled' WHERE id=k;
   ELSIF op='accept' AND r.org_id=o AND job.state='requested' THEN
    IF job.starts_at<=instant OR (sid IS NOT NULL AND load_row.state<>'confirmed') THEN RAISE EXCEPTION 'stage'; END IF;
    IF EXISTS(SELECT FROM booking WHERE resource_id=r.id AND state IN ('accepted','active','returning')
     AND starts_at<job.ends_at AND ends_at>job.starts_at) THEN RAISE EXCEPTION 'busy'; END IF;
    UPDATE booking SET state='accepted' WHERE id=k;
    IF sid IS NOT NULL THEN
     INSERT INTO shipment(org_id,sale_id,carrier_id,tracking_ref,booking_id)
     VALUES(load_row.org_id,sid,o,'LS-'||upper(replace(k::text,'-','')),k);
    END IF;
   ELSIF op='start' AND r.org_id=o AND job.state='accepted' THEN
    IF instant<job.starts_at OR instant>=job.ends_at OR (sid IS NOT NULL AND load_row.state<>'collected')
    THEN RAISE EXCEPTION 'stage'; END IF;
    IF EXISTS(SELECT FROM booking WHERE resource_id=r.id AND state IN ('active','returning')) THEN RAISE EXCEPTION 'busy'; END IF;
    UPDATE booking SET state='active',started_at=instant WHERE id=k;
    UPDATE shipment SET dispatched_at=instant WHERE booking_id=k;
   ELSIF op='return' AND sid IS NULL AND job.customer_id=o AND job.state='active' THEN
    UPDATE booking SET state='returning' WHERE id=k;
   ELSIF op='finish' AND ((sid IS NOT NULL AND job.customer_id=o AND job.state='active')
     OR (sid IS NULL AND r.org_id=o AND job.state='returning')) THEN
    UPDATE booking SET state='completed',finished_at=instant WHERE id=k;
    UPDATE shipment SET delivered_at=instant WHERE booking_id=k;
   ELSE RAISE EXCEPTION 'stage';
   END IF;
  END IF;
 END IF;
 INSERT INTO logistics_request VALUES(o,u,req,hash_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,entity_name,k);
 RETURN k;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION logistics_book(),logistics_action(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
