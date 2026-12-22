SET LOCAL search_path=ifarm,public;

CREATE TABLE trade_review (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 buyer uuid NOT NULL REFERENCES organisation,
 provider uuid NOT NULL REFERENCES organisation CHECK(provider<>buyer),
 person uuid NOT NULL REFERENCES account,
 request_id uuid NOT NULL,
 sale_id uuid UNIQUE REFERENCES sale,
 booking_id uuid UNIQUE REFERENCES booking,
 stars integer NOT NULL CHECK(stars BETWEEN 1 AND 5),
 quality integer CHECK(quality BETWEEN 1 AND 5),
 note text CHECK(length(note) BETWEEN 1 AND 400),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(buyer,person,request_id),
 CHECK(num_nonnulls(sale_id,booking_id)=1 AND (quality IS NOT NULL)=(sale_id IS NOT NULL))
);
ALTER TABLE trade_review ENABLE ROW LEVEL SECURITY;
CREATE INDEX trade_review_provider ON trade_review(provider,created_at DESC);

-- Resolve both participants from the transaction. Each farm in a manifest
-- has its own sale. Only the completed vehicle booking earns a carrier rating.
CREATE VIEW review_source AS
 SELECT s.id AS target,'farm' AS kind,s.buyer_id AS buyer,s.org_id AS provider,
  s.collected_at AS completed, concat_ws(' · ',l.pickup,l.product) AS title
 FROM sale s JOIN transport_load l ON l.id=s.id
 WHERE s.state='collected' AND NOT EXISTS(
  SELECT FROM demo_trip_sale t JOIN booking j ON j.id=t.booking_id
  LEFT JOIN demo_escrow e ON e.booking_id=j.id
  WHERE t.sale_id=s.id AND (j.state IN ('requested','accepted','active','returning')
    OR e.state IN ('held','review') OR (j.state='cancelled' AND j.started_at IS NOT NULL)))
 UNION ALL
 SELECT j.id,'carrier',j.customer_id,j.org_id,j.finished_at,r.name::text
 FROM booking j JOIN resource r ON r.id=j.resource_id
 WHERE j.state='completed' AND j.sale_id IS NOT NULL AND r.kind='vehicle'
 AND NOT EXISTS(SELECT FROM demo_escrow e WHERE e.booking_id=j.id AND e.state IN ('held','review'));

CREATE FUNCTION review_book() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org();
BEGIN
 IF NOT allowed(ARRAY['owner','buyer','manager']) THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object(
  'kind',s.kind,'target',s.target,'title',s.title,'completed',s.completed,
  'received',s.provider=o,'stars',r.stars,'quality',r.quality,'note',r.note,'created',r.created_at)
  ORDER BY s.completed DESC,s.target),'[]'::jsonb)
 FROM review_source s LEFT JOIN trade_review r ON r.sale_id=s.target OR r.booking_id=s.target
 WHERE (s.provider=o AND r.id IS NOT NULL) OR (s.buyer=o AND NOT EXISTS(
   SELECT FROM membership m WHERE m.account_id=actor() AND m.org_id=s.provider)));
END$$;

CREATE FUNCTION review_save(b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); k uuid:=(b->>'target')::uuid;
 req uuid:=(b->>'request_id')::uuid; source review_source; prior trade_review; result uuid;
BEGIN
 IF NOT allowed(ARRAY['owner','buyer','manager']) THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,26));
 SELECT * INTO prior FROM trade_review WHERE buyer=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF coalesce(prior.sale_id,prior.booking_id) IS DISTINCT FROM k
   OR (prior.sale_id IS NULL) IS DISTINCT FROM (b->>'kind'='carrier')
   OR prior.stars IS DISTINCT FROM (b->>'stars')::integer
   OR prior.quality IS DISTINCT FROM (b->>'quality')::integer
   OR prior.note IS DISTINCT FROM b->>'note' THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.id;
 END IF;
 SELECT * INTO source FROM review_source WHERE target=k AND kind=b->>'kind' AND buyer=o;
 IF NOT FOUND OR source.provider=o OR EXISTS(
  SELECT FROM membership WHERE account_id=u AND org_id=source.provider)
 THEN RAISE EXCEPTION 'denied'; END IF;
 INSERT INTO trade_review(buyer,provider,person,request_id,sale_id,booking_id,stars,quality,note)
 VALUES(o,source.provider,u,req,CASE WHEN source.kind='farm' THEN k END,
  CASE WHEN source.kind='carrier' THEN k END,(b->>'stars')::integer,(b->>'quality')::integer,b->>'note')
 RETURNING id INTO result;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,'rate','trade_review',result);
 RETURN result;
END$$;

-- Public summaries never include review IDs, individual scores, buyers or notes.
-- Keep reliability organisation-wide. Product quality uses orders for the offered product.
CREATE FUNCTION review_scores(kind_in text,keys uuid[]) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
 WITH targets AS (
  SELECT a.id,a.org_id,a.product_id FROM available a
   WHERE kind_in='offer' AND a.id=ANY(keys) AND a.packs>0
  UNION ALL
  SELECT r.id,r.org_id,NULL::uuid FROM resource r
   WHERE kind_in='vehicle' AND r.id=ANY(keys) AND r.kind='vehicle' AND r.listed
  UNION ALL
  SELECT b.id,r.org_id,NULL::uuid FROM freight_bid b JOIN resource r ON r.id=b.vehicle
   JOIN freight_call c ON c.id=b.call_id JOIN sale s ON s.id=c.sale_id
   WHERE kind_in='bid' AND b.id=ANY(keys) AND s.buyer_id=current_org() AND NOT c.closed
 ), scores AS (
  SELECT t.id,round(avg(v.stars),1) AS stars,count(*) AS reviews,
   round(avg(v.quality) FILTER(WHERE EXISTS(
    SELECT FROM sale_line l JOIN lot x ON x.id=l.lot_id
     WHERE l.sale_id=v.sale_id AND x.product_id=t.product_id)),1) AS quality,
   count(v.quality) FILTER(WHERE EXISTS(
    SELECT FROM sale_line l JOIN lot x ON x.id=l.lot_id
     WHERE l.sale_id=v.sale_id AND x.product_id=t.product_id)) AS samples
  FROM targets t JOIN trade_review v ON v.provider=t.org_id
    AND (v.sale_id IS NOT NULL)=(t.product_id IS NOT NULL)
  GROUP BY t.id
 )
 SELECT coalesce(jsonb_object_agg(id,jsonb_build_object('stars',stars,'count',reviews,
  'quality',quality,'samples',samples)),'{}'::jsonb) FROM scores
$$;
REVOKE EXECUTE ON FUNCTION review_book(),review_save(jsonb),review_scores(text,uuid[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION review_book(),review_save(jsonb),review_scores(text,uuid[]) TO ifarm_runtime;
SET LOCAL search_path=public;
