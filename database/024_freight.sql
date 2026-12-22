SET LOCAL search_path=ifarm,public;

CREATE TABLE freight_call (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 sale_id uuid NOT NULL REFERENCES sale,
 destination uuid NOT NULL REFERENCES district,
 starts_at timestamptz NOT NULL,
 ends_at timestamptz NOT NULL CHECK (ends_at > starts_at),
 closed boolean NOT NULL DEFAULT false
);
CREATE UNIQUE INDEX freight_open ON freight_call(sale_id) WHERE NOT closed;
CREATE TABLE freight_bid (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 call_id uuid NOT NULL REFERENCES freight_call,
 vehicle uuid NOT NULL REFERENCES resource,
 amount money_minor CHECK (amount > 0),
 withdrawn boolean NOT NULL DEFAULT false,
 UNIQUE(call_id,vehicle)
);

-- Neither cancellation nor removal of a direct booking should revive old offers.
CREATE FUNCTION close_freight() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF TG_TABLE_NAME='booking' THEN
  UPDATE freight_call SET closed=true WHERE sale_id=NEW.sale_id AND NOT closed;
 ELSE
  UPDATE freight_call SET closed=true WHERE sale_id=NEW.id AND NOT closed;
 END IF;
 RETURN NEW;
END$$;
CREATE TRIGGER freight_booked AFTER INSERT ON booking FOR EACH ROW
 WHEN (NEW.sale_id IS NOT NULL) EXECUTE FUNCTION close_freight();
CREATE TRIGGER freight_ended AFTER UPDATE OF state ON sale FOR EACH ROW
 WHEN (NEW.state<>'confirmed') EXECUTE FUNCTION close_freight();

CREATE FUNCTION freight_board() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org();
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',c.id,'district',d.name,'start',c.starts_at,'end',c.ends_at,
  'pickup',l.pickup,'packs',l.packs,'product',l.product,
  'sale',CASE WHEN l.buyer_id=o THEN l.id END,'bids',v.entries
 ) ORDER BY c.starts_at,c.id),'[]'::jsonb)
 FROM freight_call c JOIN transport_load l ON l.id=c.sale_id JOIN district d ON d.id=c.destination
 CROSS JOIN LATERAL (
  SELECT jsonb_agg(jsonb_build_object('id',b.id,'vehicle',r.name,'capacity',r.capacity,
   'amount',b.amount,'unavailable',b.withdrawn OR NOT r.listed OR NOT p.active OR EXISTS(
     SELECT FROM booking j WHERE j.resource_id=r.id AND j.state IN ('accepted','active','returning')
     AND j.starts_at<c.ends_at AND j.ends_at>c.starts_at))
   ORDER BY b.amount NULLS LAST,r.name,b.id) entries
  FROM freight_bid b JOIN resource r ON r.id=b.vehicle JOIN organisation p ON p.id=r.org_id
  WHERE b.call_id=c.id AND o IN (l.buyer_id,r.org_id)
 ) v WHERE NOT c.closed AND l.state='confirmed' AND c.starts_at>now() AND v.entries IS NOT NULL);
END$$;

CREATE FUNCTION freight_save(req uuid,hash_in text,b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); op text:=b->>'action'; prior logistics_request;
 sid uuid:=(b->>'sale')::uuid; k uuid; r resource; l transport_load; c freight_call; q freight_bid;
 target uuid; dest uuid; first_time timestamptz:=(b->>'start')::timestamptz;
 last_time timestamptz:=(b->>'end')::timestamptz; price bigint:=(b->>'amount')::bigint;
 entity_name text:='freight_bid';
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,11));
 SELECT * INTO prior FROM logistics_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op='close_call' THEN
  SELECT * INTO c FROM freight_call WHERE id=(b->>'call')::uuid;
  sid:=c.sale_id;
 ELSIF op IN ('bid','withdraw_bid','award') THEN
  SELECT * INTO q FROM freight_bid WHERE id=(b->>'bid')::uuid;
  SELECT * INTO c FROM freight_call WHERE id=q.call_id;
  sid:=c.sale_id;
 ELSIF op<>'invite' THEN RAISE EXCEPTION 'denied';
 END IF;
 -- Use the same sale then resource lock order as direct bookings.
 PERFORM FROM sale WHERE id=sid FOR UPDATE;
 SELECT * INTO l FROM transport_load WHERE id=sid;
 IF NOT FOUND OR (op IN ('invite','close_call','award') AND l.buyer_id<>o)
 THEN RAISE EXCEPTION 'denied'; END IF;
 IF l.state<>'confirmed' OR EXISTS(SELECT FROM booking WHERE sale_id=sid AND state<>'cancelled')
 THEN RAISE EXCEPTION 'stage'; END IF;
 IF op='invite' THEN
  IF first_time<=clock_timestamp() OR last_time<=first_time OR last_time-first_time>interval '720 hours'
  THEN RAISE EXCEPTION 'invalid window' USING ERRCODE='22023'; END IF;
  SELECT id INTO dest FROM district WHERE name=b->>'district' AND country='LS';
  IF NOT FOUND THEN RAISE EXCEPTION 'invalid district' USING ERRCODE='22023'; END IF;
  IF coalesce(jsonb_array_length(b->'vehicles'),0) NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'denied'; END IF;
  UPDATE freight_call SET closed=true WHERE sale_id=sid AND NOT closed AND starts_at<=clock_timestamp();
  INSERT INTO freight_call(sale_id,destination,starts_at,ends_at) VALUES(sid,dest,first_time,last_time) RETURNING id INTO k;
  entity_name:='freight_call';
  FOR target IN SELECT value::uuid FROM jsonb_array_elements_text(b->'vehicles') ORDER BY 1 LOOP
   SELECT * INTO r FROM resource WHERE id=target AND listed AND kind='vehicle' AND org_id<>o FOR UPDATE;
   IF NOT FOUND OR NOT EXISTS(SELECT FROM organisation WHERE id=r.org_id AND active) THEN RAISE EXCEPTION 'denied'; END IF;
   IF r.capacity<l.packs THEN RAISE EXCEPTION 'capacity exceeded' USING ERRCODE='22023'; END IF;
   INSERT INTO freight_bid(call_id,vehicle) VALUES(k,target);
  END LOOP;
 ELSE
  SELECT * INTO c FROM freight_call WHERE id=c.id FOR UPDATE;
  IF c.closed OR c.starts_at<=clock_timestamp() THEN RAISE EXCEPTION 'stage'; END IF;
  IF op='close_call' THEN
   UPDATE freight_call SET closed=true WHERE id=c.id;
   k:=c.id; entity_name:='freight_call';
  ELSE
   SELECT * INTO r FROM resource WHERE id=q.vehicle AND kind='vehicle' AND listed FOR UPDATE;
   IF NOT FOUND OR (op<>'award' AND r.org_id<>o) THEN RAISE EXCEPTION 'denied'; END IF;
   SELECT * INTO q FROM freight_bid WHERE id=q.id FOR UPDATE;
   IF q.withdrawn OR c.starts_at<=clock_timestamp() THEN RAISE EXCEPTION 'stage'; END IF;
   k:=q.id;
   IF op='withdraw_bid' THEN
    UPDATE freight_bid SET withdrawn=true WHERE id=k;
   ELSE
    IF NOT EXISTS(SELECT FROM organisation WHERE id=r.org_id AND active) OR r.capacity<l.packs OR price IS NULL
    THEN RAISE EXCEPTION 'stage'; END IF;
    IF EXISTS(SELECT FROM booking WHERE resource_id=r.id AND state IN ('accepted','active','returning')
     AND starts_at<c.ends_at AND ends_at>c.starts_at) THEN RAISE EXCEPTION 'busy'; END IF;
    IF op='bid' THEN
     IF q.amount IS NOT NULL THEN RAISE EXCEPTION 'stage'; END IF;
     UPDATE freight_bid SET amount=price WHERE id=k;
    ELSE
     IF q.amount IS DISTINCT FROM price THEN RAISE EXCEPTION 'price changed'; END IF;
     INSERT INTO booking(org_id,resource_id,customer_id,starts_at,ends_at,state,quote_minor,sale_id,destination)
     VALUES(r.org_id,r.id,o,c.starts_at,c.ends_at,'accepted',q.amount,sid,c.destination) RETURNING id INTO k;
     INSERT INTO shipment(org_id,sale_id,carrier_id,tracking_ref,booking_id)
     VALUES(l.org_id,sid,r.org_id,'LS-'||upper(replace(k::text,'-','')),k);
     entity_name:='booking';
    END IF;
   END IF;
  END IF;
 END IF;
 INSERT INTO logistics_request VALUES(o,u,req,hash_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,entity_name,k);
 RETURN k;
END$$;
REVOKE EXECUTE ON FUNCTION close_freight(),freight_board(),freight_save(uuid,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION freight_board(),freight_save(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
