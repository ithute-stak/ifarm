SET LOCAL search_path=ifarm,public;

-- The first stop remains the existing freight call and shipment anchor.
-- Every stop, including that first one, participates in the same lock checks.
ALTER TABLE freight_call ADD COLUMN booking_id uuid UNIQUE REFERENCES booking;
CREATE TABLE freight_stop (
 call_id uuid NOT NULL REFERENCES freight_call,
 position integer NOT NULL CHECK(position BETWEEN 1 AND 20),
 sale_id uuid NOT NULL REFERENCES sale,
 state_at_cancel text, collected_at_cancel timestamptz,
 PRIMARY KEY(call_id,position), UNIQUE(call_id,sale_id)
);
CREATE INDEX freight_stop_sale ON freight_stop(sale_id);

CREATE FUNCTION manifest_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF TG_OP='INSERT' THEN
  -- Direct bookings lock their sale first. A direct request supersedes
  -- an open invitation but must never split an awarded trip.
  IF EXISTS(SELECT FROM freight_stop f JOIN freight_call c ON c.id=f.call_id
   JOIN booking j ON j.id=c.booking_id WHERE f.sale_id=NEW.sale_id AND j.state<>'cancelled')
  THEN RAISE EXCEPTION 'stage'; END IF;
  UPDATE freight_call c SET closed=true FROM freight_stop f
   WHERE f.call_id=c.id AND f.sale_id=NEW.sale_id AND NOT c.closed;
 ELSIF NEW.state='cancelled' AND OLD.state<>'cancelled' THEN
  -- Later collections on a replacement trip must not update the old carrier's history.
  UPDATE freight_stop f SET state_at_cancel=s.state,collected_at_cancel=s.collected_at
  FROM freight_call c,sale s WHERE f.call_id=c.id AND s.id=f.sale_id AND c.booking_id=NEW.id;
 ELSIF NEW.state='active' AND EXISTS(
  SELECT FROM freight_call c JOIN freight_stop f ON f.call_id=c.id JOIN sale s ON s.id=f.sale_id
  WHERE c.booking_id=NEW.id AND s.state<>'collected')
 THEN RAISE EXCEPTION 'missing pickups';
 END IF;
 RETURN NEW;
END$$;
CREATE TRIGGER manifest_booking BEFORE INSERT OR UPDATE OF state ON booking
 FOR EACH ROW WHEN (NEW.sale_id IS NOT NULL) EXECUTE FUNCTION manifest_guard();

CREATE FUNCTION manifest_sale_change() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 UPDATE freight_call c SET closed=true FROM freight_stop f
 WHERE f.call_id=c.id AND f.sale_id=NEW.id AND NOT c.closed;
 IF NEW.state IN ('expired','disputed','cancelled') THEN
  UPDATE booking j SET state='cancelled' FROM freight_call c JOIN freight_stop f ON f.call_id=c.id
  WHERE f.sale_id=NEW.id AND c.booking_id=j.id AND j.state='accepted';
 END IF;
 RETURN NEW;
END$$;
CREATE TRIGGER manifest_sale AFTER UPDATE OF state ON sale FOR EACH ROW
 WHEN (NEW.state<>'confirmed') EXECUTE FUNCTION manifest_sale_change();

ALTER FUNCTION freight_save(uuid,text,jsonb) RENAME TO freight_single_save;
REVOKE EXECUTE ON FUNCTION freight_single_save(uuid,text,jsonb) FROM ifarm_runtime;

CREATE FUNCTION freight_save(req uuid,hash_in text,b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE
 o uuid:=current_org(); op text:=b->>'action'; ids uuid[]; cid uuid; k uuid;
 prior logistics_request; total bigint; n integer; minimum_capacity bigint;
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,11));
 SELECT * INTO prior FROM logistics_request WHERE org_id=o AND person=actor() AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op='invite' THEN
  ids:=ARRAY[(b->>'sale')::uuid] || ARRAY(SELECT value::uuid FROM jsonb_array_elements_text(b->'additional_sales'));
  IF cardinality(ids)>20 OR cardinality(ids)<>(SELECT count(DISTINCT x) FROM unnest(ids) AS t(x))
  THEN RAISE EXCEPTION 'invalid stops' USING ERRCODE='22023'; END IF;
 ELSIF op='award' THEN
  SELECT q.call_id INTO cid FROM freight_bid q JOIN freight_call c ON c.id=q.call_id
   JOIN sale s ON s.id=c.sale_id WHERE q.id=(b->>'bid')::uuid AND s.buyer_id=o;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  ids:=ARRAY(SELECT sale_id FROM freight_stop WHERE call_id=cid ORDER BY position);
 END IF;
 IF cardinality(ids)>0 THEN
  -- Shared deterministic order for overlapping manifests, regardless of itinerary.
  PERFORM FROM sale WHERE id=ANY(ids) ORDER BY id FOR UPDATE;
  SELECT count(*),sum(packs) INTO n,total FROM transport_load WHERE id=ANY(ids) AND buyer_id=o;
  IF n<>cardinality(ids) THEN RAISE EXCEPTION 'denied'; END IF;
  IF EXISTS(SELECT FROM sale WHERE id=ANY(ids) AND state<>'confirmed')
   OR EXISTS(SELECT FROM booking WHERE sale_id=ANY(ids) AND state<>'cancelled')
   OR EXISTS(SELECT FROM freight_stop f JOIN freight_call c ON c.id=f.call_id
    JOIN booking j ON j.id=c.booking_id WHERE f.sale_id=ANY(ids) AND j.state<>'cancelled')
  THEN RAISE EXCEPTION 'stage'; END IF;
  IF op='invite' AND EXISTS(SELECT FROM freight_call c WHERE NOT c.closed AND c.starts_at>clock_timestamp()
   AND (c.sale_id=ANY(ids) OR EXISTS(SELECT FROM freight_stop f WHERE f.call_id=c.id AND f.sale_id=ANY(ids))))
  THEN RAISE EXCEPTION 'open trip'; END IF;
 END IF;

 -- Reuse existing visibility, pricing, time window and calendar checks.
 -- This call holds all relevant vehicle locks until transaction end.
 k:=freight_single_save(req,hash_in,b);
 IF cardinality(ids)>1 THEN
  SELECT min(r.capacity) INTO minimum_capacity FROM freight_bid q JOIN resource r ON r.id=q.vehicle
   WHERE (op='invite' AND q.call_id=k) OR (op='award' AND q.id=(b->>'bid')::uuid);
  IF minimum_capacity IS NULL OR minimum_capacity<total
  THEN RAISE EXCEPTION 'capacity exceeded' USING ERRCODE='22023'; END IF;
  IF op='invite' THEN
   INSERT INTO freight_stop(call_id,position,sale_id)
    SELECT k,ord,id FROM unnest(ids) WITH ORDINALITY AS t(id,ord);
  ELSE
   UPDATE freight_call SET booking_id=k WHERE id=cid;
  END IF;
 END IF;
 RETURN k;
END$$;

-- Only buyer and participating provider see the route. Losing providers
-- lose access on award. Never pass other sellers' IDs or pins to carriers.
CREATE FUNCTION manifests() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org();
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN (SELECT coalesce(jsonb_object_agg(m.key,m.stops),'{}'::jsonb) FROM (
  SELECT coalesce(c.booking_id,c.id) AS key,
   jsonb_agg(jsonb_build_object('pickup',l.pickup,'product',l.product,'packs',l.packs,
    'state',coalesce(f.state_at_cancel,s.state),
    'collected_at',CASE WHEN f.state_at_cancel IS NULL THEN s.collected_at ELSE f.collected_at_cancel END,
    'sale',CASE WHEN s.buyer_id=o THEN s.id END)
    ORDER BY f.position) AS stops
  FROM freight_call c JOIN freight_stop f ON f.call_id=c.id JOIN sale s ON s.id=f.sale_id
   JOIN transport_load l ON l.id=s.id LEFT JOIN booking j ON j.id=c.booking_id
  WHERE (j.id IS NOT NULL AND o IN(j.customer_id,j.org_id))
   OR (NOT c.closed AND c.starts_at>now() AND (s.buyer_id=o OR EXISTS(
    SELECT FROM freight_bid q JOIN resource r ON r.id=q.vehicle WHERE q.call_id=c.id AND r.org_id=o)))
  GROUP BY c.id
 ) m);
END$$;
REVOKE EXECUTE ON FUNCTION manifest_guard(),manifest_sale_change(),freight_save(uuid,text,jsonb),manifests() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION freight_save(uuid,text,jsonb),manifests() TO ifarm_runtime;
SET LOCAL search_path=public;
