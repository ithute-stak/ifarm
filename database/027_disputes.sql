SET LOCAL search_path=ifarm,public;

-- Appointment is operator-only and bound to a person and workspace.
CREATE TABLE dispute_reviewer (
 person uuid REFERENCES account, workspace uuid REFERENCES organisation,
 valid_until date NOT NULL, PRIMARY KEY(person,workspace)
);
CREATE TABLE delivery_dispute (
 escrow_id uuid PRIMARY KEY REFERENCES demo_escrow,
 opened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 reason text NOT NULL DEFAULT 'automatic' CHECK(reason IN
  ('automatic','damage','missing','wrong_product','failed_delivery')),
 details text CHECK(length(details) BETWEEN 5 AND 1000),
 photo bytea CHECK(octet_length(photo) BETWEEN 1 AND 1048576),
 reported_by uuid REFERENCES account,
 reviewer uuid REFERENCES account,
 decision text CHECK(length(decision) BETWEEN 5 AND 1000),
 resolved_at timestamptz,
 CHECK((reviewer IS NULL)=(resolved_at IS NULL) AND (decision IS NULL)=(reviewer IS NULL))
);
ALTER TABLE delivery_dispute ENABLE ROW LEVEL SECURITY;
ALTER TABLE dispute_reviewer ENABLE ROW LEVEL SECURITY;
ALTER TABLE demo_allocation ADD COLUMN line_id uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE,
 ADD COLUMN refund money_minor CHECK(refund<=amount);
ALTER TABLE demo_escrow DROP CONSTRAINT demo_escrow_state_check,
 ADD CHECK(state IN ('held','released','refunded','review','partial'));

-- A resolved complaint must not allow another payment for the same goods.
CREATE OR REPLACE VIEW demo_reserved AS
 SELECT a.sale_id FROM demo_allocation a JOIN demo_escrow e ON e.id=a.escrow_id
 WHERE a.sale_id IS NOT NULL AND (e.state<>'refunded' OR EXISTS(
  SELECT FROM delivery_dispute d WHERE d.escrow_id=e.id));

INSERT INTO delivery_dispute(escrow_id,opened_at)
 SELECT id,changed_at FROM demo_escrow WHERE state='review';
CREATE FUNCTION queue_dispute() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 INSERT INTO delivery_dispute(escrow_id) VALUES(NEW.id);
 RETURN NEW;
END$$;
CREATE TRIGGER queue_dispute AFTER UPDATE OF state ON demo_escrow FOR EACH ROW
 WHEN (NEW.state='review' AND OLD.state<>'review') EXECUTE FUNCTION queue_dispute();

CREATE FUNCTION can_review(k uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT allowed(ARRAY['owner','buyer']) AND EXISTS(
  SELECT FROM dispute_reviewer WHERE person=actor() AND workspace=current_org() AND valid_until>=current_date)
 AND NOT EXISTS(SELECT FROM membership m WHERE m.account_id=actor() AND m.org_id IN
  (SELECT buyer FROM demo_escrow WHERE id=k UNION SELECT recipient FROM demo_allocation WHERE escrow_id=k))
$$;

CREATE FUNCTION dispute_board() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id',e.id,'buyer',e.buyer=current_org(),'reason',d.reason,'details',d.details,
  'photo',d.photo IS NOT NULL,'opened',d.opened_at,'booking_state',j.state,
  'decision',d.decision,'resolved',d.resolved_at,'total',e.total,
  'lines',(SELECT jsonb_agg(jsonb_build_object('id',a.line_id,'sale',a.sale_id,
   'amount',a.amount,'refund',a.refund,'collected',coalesce(s.state_at_cancel,v.state)='collected',
   'area',l.pickup,'product',l.product,'packs',l.packs) ORDER BY a.sale_id)
   FROM demo_allocation a LEFT JOIN sale v ON v.id=a.sale_id
   LEFT JOIN transport_load l ON l.id=a.sale_id
   LEFT JOIN freight_call c ON c.booking_id=e.booking_id
   LEFT JOIN freight_stop s ON s.call_id=c.id AND s.sale_id=a.sale_id
   WHERE a.escrow_id=e.id)
 ) ORDER BY d.opened_at DESC),'[]'::jsonb)
 FROM delivery_dispute d JOIN demo_escrow e ON e.id=d.escrow_id JOIN booking j ON j.id=e.booking_id
 WHERE e.buyer=current_org() OR (d.resolved_at IS NULL AND can_review(e.id)));
END$$;

CREATE FUNCTION dispute_photo(k uuid) RETURNS bytea LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE content bytea;
BEGIN
 SELECT d.photo INTO content FROM delivery_dispute d JOIN demo_escrow e ON e.id=d.escrow_id
 WHERE e.id=k AND ((e.buyer=current_org() AND allowed(ARRAY['owner','buyer']))
  OR (d.resolved_at IS NULL AND can_review(k)));
 IF content IS NULL THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN content;
END$$;

CREATE FUNCTION dispute_action(req uuid,hash_in text,b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE u uuid:=actor(); o uuid:=current_org(); k uuid:=(b->>'escrow')::uuid;
 op text:=b->>'action'; prior logistics_request; e demo_escrow; j booking;
 d delivery_dispute; returned bigint; changed integer;
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 IF op='report_issue' THEN
  IF NOT EXISTS(SELECT FROM demo_escrow WHERE id=k AND buyer=o) THEN RAISE EXCEPTION 'denied'; END IF;
 ELSIF op='resolve_issue' THEN
  IF NOT can_review(k) THEN RAISE EXCEPTION 'denied'; END IF;
 ELSE RAISE EXCEPTION 'denied';
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,11));
 SELECT * INTO prior FROM logistics_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 -- Same lock order as delivery confirmation and cancellation.
 SELECT * INTO j FROM booking WHERE id=(SELECT booking_id FROM demo_escrow WHERE id=k) FOR UPDATE;
 SELECT * INTO e FROM demo_escrow WHERE id=k FOR UPDATE;
 IF NOT FOUND OR e.state NOT IN ('held','review') THEN RAISE EXCEPTION 'case changed'; END IF;
 IF op='report_issue' THEN
  IF e.state='held' THEN
   UPDATE demo_escrow SET state='review',changed_at=clock_timestamp() WHERE id=k;
  END IF;
  UPDATE delivery_dispute SET reported_by=u,reason=b->>'reason',details=b->>'details',
   photo=decode(b->>'photo','base64') WHERE escrow_id=k AND reason='automatic' AND resolved_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'case changed'; END IF;
 ELSE
  SELECT * INTO d FROM delivery_dispute WHERE escrow_id=k FOR UPDATE;
  IF NOT FOUND OR e.state<>'review' OR d.resolved_at IS NOT NULL OR d.reason IS DISTINCT FROM b->>'reason'
   OR j.state IS DISTINCT FROM b->>'booking_state' THEN RAISE EXCEPTION 'case changed'; END IF;
  -- Only an explicit failed-delivery finding can end a trip still in transit.
  IF j.state='active' AND d.reason='failed_delivery' THEN
   UPDATE booking SET state='cancelled' WHERE id=j.id;
  ELSIF j.state NOT IN ('completed','cancelled') THEN RAISE EXCEPTION 'case changed';
  END IF;
  UPDATE demo_allocation a SET refund=x.refund
   FROM jsonb_to_recordset(b->'lines') x(id uuid,refund bigint)
   WHERE a.escrow_id=k AND a.line_id=x.id AND x.refund BETWEEN 0 AND a.amount;
  GET DIAGNOSTICS changed=ROW_COUNT;
  IF changed<>jsonb_array_length(b->'lines') OR changed<>(SELECT count(*) FROM demo_allocation WHERE escrow_id=k)
   OR EXISTS(SELECT FROM demo_allocation a JOIN sale s ON s.id=a.sale_id
     LEFT JOIN freight_call c ON c.booking_id=j.id
     LEFT JOIN freight_stop f ON f.call_id=c.id AND f.sale_id=s.id
     WHERE a.escrow_id=k AND a.refund<a.amount AND coalesce(f.state_at_cancel,s.state)<>'collected')
  THEN RAISE EXCEPTION 'invalid refund'; END IF;
  SELECT sum(refund) INTO returned FROM demo_allocation WHERE escrow_id=k;
  UPDATE delivery_dispute SET reviewer=u,decision=b->>'decision',resolved_at=clock_timestamp() WHERE escrow_id=k;
  UPDATE demo_escrow SET changed_at=clock_timestamp(),
   state=CASE WHEN returned=total THEN 'refunded' WHEN returned=0 THEN 'released' ELSE 'partial' END
   WHERE id=k;
 END IF;
 INSERT INTO logistics_request VALUES(o,u,req,hash_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,'delivery_dispute',k);
 RETURN k;
END$$;
CREATE OR REPLACE FUNCTION demo_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org();
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
 'quotes', (SELECT coalesce(jsonb_object_agg(q.id,jsonb_build_object('items',q.items,
  'transport',q.quote_minor,'total',q.total)),'{}'::jsonb) FROM demo_trip_quote q WHERE q.customer_id=o),
 'payments',(SELECT coalesce(jsonb_object_agg(e.booking_id,jsonb_build_object(
  'id',e.id,'state',e.state,'held_at',e.held_at,'changed_at',e.changed_at,'total',e.total,
  'items',(SELECT jsonb_agg(jsonb_build_object('sale',a.sale_id,'amount',a.amount) ORDER BY a.sale_id)
   FROM demo_allocation a WHERE a.escrow_id=e.id AND a.sale_id IS NOT NULL),
  'transport',(SELECT amount FROM demo_allocation WHERE escrow_id=e.id AND sale_id IS NULL)
 )),'{}'::jsonb) FROM demo_escrow e WHERE e.buyer=o),
 'shares',ARRAY(SELECT jsonb_build_object('sale',a.sale_id,
  'booking',CASE WHEN a.sale_id IS NULL THEN e.booking_id END,
  'amount',a.amount,'refund',a.refund,'state',e.state,'updated',coalesce(e.changed_at,e.held_at))
  FROM demo_allocation a JOIN demo_escrow e ON e.id=a.escrow_id
  WHERE a.recipient=o ORDER BY e.held_at DESC,a.sale_id)
 );
END$$;
REVOKE EXECUTE ON FUNCTION queue_dispute(),can_review(uuid),dispute_board(),dispute_photo(uuid),dispute_action(uuid,text,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION dispute_board(),dispute_photo(uuid),dispute_action(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
