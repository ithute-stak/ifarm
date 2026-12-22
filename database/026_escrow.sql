SET LOCAL search_path=ifarm,public;

-- Simulation only. No account credentials, provider callbacks or cash postings.
CREATE TABLE demo_escrow (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 booking_id uuid NOT NULL UNIQUE REFERENCES booking,
 buyer uuid NOT NULL REFERENCES organisation,
 total money_minor NOT NULL CHECK(total BETWEEN 1 AND 9007199254740990),
 state text NOT NULL DEFAULT 'held' CHECK(state IN ('held','released','refunded','review')),
 held_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 changed_at timestamptz,
 CHECK ((state='held')=(changed_at IS NULL))
);
CREATE TABLE demo_allocation (
 escrow_id uuid NOT NULL REFERENCES demo_escrow,
 recipient uuid NOT NULL REFERENCES organisation,
 sale_id uuid REFERENCES sale,
 amount money_minor NOT NULL CHECK(amount>0),
 UNIQUE NULLS NOT DISTINCT (escrow_id,sale_id)
);
CREATE INDEX demo_recipient ON demo_allocation(recipient);
CREATE INDEX demo_sale ON demo_allocation(sale_id);
ALTER TABLE demo_escrow ENABLE ROW LEVEL SECURITY;
ALTER TABLE demo_allocation ENABLE ROW LEVEL SECURITY;

-- A manifest includes the anchor already. Fall back to the booking's sole sale.
CREATE VIEW demo_trip_sale AS
 SELECT j.id AS booking_id,j.customer_id,coalesce(f.sale_id,j.sale_id) AS sale_id
 FROM booking j LEFT JOIN freight_call c ON c.booking_id=j.id
 LEFT JOIN freight_stop f ON f.call_id=c.id WHERE j.sale_id IS NOT NULL;

-- Both simulation paths take the same sale locks before checking eligibility.
CREATE VIEW demo_reserved AS
 SELECT a.sale_id FROM demo_allocation a JOIN demo_escrow e ON e.id=a.escrow_id
 WHERE a.sale_id IS NOT NULL AND e.state<>'refunded';
CREATE OR REPLACE VIEW finance_sales AS
 SELECT s.id,s.org_id,s.buyer_id,sum(l.total_minor) AS amount
 FROM sale s JOIN sale_line l ON l.sale_id=s.id
 WHERE s.state='collected' AND s.currency='LSL'
 AND NOT EXISTS(SELECT FROM demo_reserved r WHERE r.sale_id=s.id)
 GROUP BY s.id HAVING sum(l.total_minor) BETWEEN 1 AND 9007199254740990;

CREATE VIEW demo_trip_quote AS
 SELECT j.id,j.customer_id,j.org_id,j.quote_minor,
  sum(v.amount)+j.quote_minor AS total,
  jsonb_agg(jsonb_build_object('sale',s.id,'amount',v.amount) ORDER BY s.id) AS items
 FROM booking j JOIN demo_trip_sale t ON t.booking_id=j.id JOIN sale s ON s.id=t.sale_id
 CROSS JOIN LATERAL (SELECT sum(l.total_minor) amount FROM sale_line l WHERE l.sale_id=s.id) v
 WHERE j.state='accepted' AND j.quote_minor>0 AND NOT EXISTS(
  SELECT FROM demo_escrow e WHERE e.booking_id=j.id)
 GROUP BY j.id
 HAVING bool_and(s.buyer_id=j.customer_id AND s.currency='LSL' AND s.state='confirmed'
  AND coalesce(v.amount,0)>0 AND NOT EXISTS(SELECT FROM demo_reserved r WHERE r.sale_id=s.id)
  AND NOT EXISTS(SELECT FROM payment p WHERE p.sale_id=s.id AND p.state<>'declined'))
 AND sum(v.amount)+j.quote_minor BETWEEN 1 AND 9007199254740990;

CREATE FUNCTION demo_hold(req uuid,hash_in text,b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); prior logistics_request; k uuid;
 job uuid:=(b->>'booking')::uuid; q demo_trip_quote;
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 OR NOT EXISTS(SELECT FROM booking WHERE id=job AND customer_id=o AND sale_id IS NOT NULL)
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,11));
 SELECT * INTO prior FROM logistics_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 PERFORM FROM sale WHERE id IN (SELECT sale_id FROM demo_trip_sale WHERE booking_id=job)
 ORDER BY id FOR UPDATE;
 PERFORM FROM booking WHERE id=job FOR UPDATE;
 SELECT * INTO q FROM demo_trip_quote WHERE id=job AND customer_id=o;
 IF NOT FOUND OR q.total IS DISTINCT FROM (b->>'expected')::numeric THEN RAISE EXCEPTION 'escrow changed'; END IF;
 INSERT INTO demo_escrow(booking_id,buyer,total) VALUES(job,o,q.total) RETURNING id INTO k;
 INSERT INTO demo_allocation(escrow_id,recipient,sale_id,amount)
 SELECT k,s.org_id,s.id,x.amount FROM jsonb_to_recordset(q.items) x(sale uuid,amount bigint)
 JOIN sale s ON s.id=x.sale;
 INSERT INTO demo_allocation(escrow_id,recipient,amount) VALUES(k,q.org_id,q.quote_minor);
 IF (SELECT sum(amount) FROM demo_allocation WHERE escrow_id=k)<>q.total
 THEN RAISE EXCEPTION 'escrow changed'; END IF;
 INSERT INTO logistics_request VALUES(o,u,req,hash_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,'held','demo_escrow',k);
 RETURN k;
END$$;

CREATE FUNCTION demo_settle() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE e demo_escrow; outcome text;
BEGIN
 SELECT * INTO e FROM demo_escrow WHERE booking_id=NEW.id AND state='held' FOR UPDATE;
 IF NOT FOUND THEN RETURN NEW; END IF;
 IF NEW.state='completed' THEN
  IF OLD.state<>'active' OR current_org() IS DISTINCT FROM e.buyer OR NEW.finished_at IS NULL
   OR EXISTS(SELECT FROM demo_allocation a JOIN sale s ON s.id=a.sale_id
     WHERE a.escrow_id=e.id AND s.state<>'collected')
  THEN RAISE EXCEPTION 'escrow changed'; END IF;
  outcome:='released';
 ELSIF EXISTS(SELECT FROM demo_allocation a JOIN sale s ON s.id=a.sale_id
   WHERE a.escrow_id=e.id AND s.state IN ('collected','disputed')) THEN
  outcome:='review';
 ELSE
  outcome:='refunded';
 END IF;
 UPDATE demo_escrow SET state=outcome,changed_at=clock_timestamp() WHERE id=e.id;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id)
 VALUES(e.buyer,actor(),outcome,'demo_escrow',e.id);
 RETURN NEW;
END$$;
CREATE TRIGGER demo_delivery AFTER UPDATE OF state ON booking FOR EACH ROW
 WHEN (NEW.state IN ('completed','cancelled') AND OLD.state<>NEW.state)
 EXECUTE FUNCTION demo_settle();

CREATE FUNCTION demo_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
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
  'amount',a.amount,'state',e.state,'updated',coalesce(e.changed_at,e.held_at))
  FROM demo_allocation a JOIN demo_escrow e ON e.id=a.escrow_id
  WHERE a.recipient=o ORDER BY e.held_at DESC,a.sale_id)
 );
END$$;
REVOKE EXECUTE ON FUNCTION demo_hold(uuid,text,jsonb),demo_settle(),demo_book() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION demo_hold(uuid,text,jsonb),demo_book() TO ifarm_runtime;
SET LOCAL search_path=public;
