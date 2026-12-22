SET LOCAL search_path=ifarm,public;

-- Quotes are calculated on demand. Neither buyer coordinates nor private site
-- locations are stored in the checkout history.
CREATE TABLE nearby_checkout(
 id uuid PRIMARY KEY, buyer uuid NOT NULL REFERENCES organisation,
 person uuid NOT NULL REFERENCES account, request_id uuid NOT NULL,
 fingerprint text NOT NULL,orders uuid[] NOT NULL, UNIQUE(buyer,person,request_id)
);
ALTER TABLE nearby_checkout ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION nearby_plans(b jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,public,pg_temp AS $$
DECLARE o uuid:=current_org(); wanted integer:=(b->>'packs')::integer;
 radius_m integer:=(b->>'metres')::integer;
 origin geography:=ST_SetSRID(ST_MakePoint((b->>'lon')::float8,(b->>'lat')::float8),4326)::geography;
BEGIN
 IF NOT allowed(ARRAY['owner','manager','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
 IF wanted NOT BETWEEN 2 AND 1000000 OR radius_m NOT BETWEEN 1 AND 300000 THEN RETURN '[]'::jsonb; END IF;
 RETURN (WITH candidates AS MATERIALIZED (
  SELECT a.id,a.pack_name,a.pack_size,a.price_minor,a.area_name,a.packs,p.base_unit,l.grade,
         ST_Distance(a.centre,origin) metres
  FROM available a JOIN product p ON p.id=a.product_id JOIN lot l ON l.id=a.lot_id
  WHERE p.code=b->>'product' AND a.org_id<>o AND a.currency='LSL' AND a.price_minor>0
   AND a.packs>0 AND ST_DWithin(a.centre,origin,radius_m)
 ), ranked AS (
  SELECT c.*,strategy,
   row_number() OVER priority AS pos,
   sum(packs) OVER (priority ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS previous
  FROM candidates c CROSS JOIN (VALUES ('price'),('distance')) modes(strategy)
  WINDOW priority AS (PARTITION BY pack_name,pack_size,grade,base_unit,strategy
   ORDER BY CASE WHEN strategy='price' THEN price_minor END,metres,price_minor,id)
 ), allocation AS (
  SELECT *,least(packs,wanted-coalesce(previous,0))::int AS take FROM ranked
  WHERE coalesce(previous,0)<wanted AND pos<=50
 ), plans AS (
  SELECT strategy,pack_name,pack_size,grade,base_unit,sum(price_minor::numeric*take) AS total,
   jsonb_agg(jsonb_build_object('offer',id,'packs',take,'area',area_name,
    'km',round((metres/1000)::numeric,1),'price',price_minor) ORDER BY metres,id) AS lines
  FROM allocation GROUP BY strategy,pack_name,pack_size,grade,base_unit
  HAVING sum(take)=wanted AND count(*)>1 AND sum(price_minor::numeric*take)<=9007199254740991
 ), distinct_plans AS (
  SELECT DISTINCT ON (lines) * FROM plans ORDER BY lines,strategy DESC
 ), quotes AS (
  SELECT jsonb_build_object('strategy',strategy,'pack',pack_name,'size',pack_size::text,
    'unit',base_unit,'grade',grade,'total',total,'lines',lines) AS quote
  FROM distinct_plans ORDER BY total,pack_name,pack_size,grade,strategy LIMIT 20
 )
 SELECT coalesce(jsonb_agg(quote || jsonb_build_object('token',
  encode(sha256(convert_to(quote::text,'UTF8')),'hex')) ORDER BY (quote->>'total')::numeric,quote::text),'[]'::jsonb)
 FROM quotes);
END$$;

CREATE FUNCTION nearby_reserve(b jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org();u uuid:=actor();req uuid:=(b->>'request_id')::uuid;
 signature text:=encode(sha256(convert_to(b::text,'UTF8')),'hex'); prior nearby_checkout;
 cart uuid:=gen_random_uuid(); plan jsonb; part jsonb; k uuid; ids uuid[]:='{}';
BEGIN
 IF NOT allowed(ARRAY['owner','manager','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,20));
 SELECT * INTO prior FROM nearby_checkout WHERE buyer=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>signature THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN jsonb_build_object('checkout',prior.id,'orders',prior.orders);
 END IF;
 SELECT value INTO plan FROM jsonb_array_elements(nearby_plans(b)) WHERE value->>'token'=b->>'token';
 IF NOT FOUND THEN RAISE EXCEPTION 'plan changed'; END IF;
 -- Match cooperative checkout's lock order. Each hold independently rechecks
 -- the ledger. A failure rolls the entire transaction back, including outbox events.
 FOR part IN SELECT value FROM jsonb_array_elements(plan->'lines') ORDER BY value->>'offer' LOOP
  k:=hold_offer((part->>'offer')::uuid,(part->>'packs')::integer,(part->>'price')::bigint,
    (plan->>'size')::numeric,gen_random_uuid(),cart);
  ids:=array_append(ids,k);
 END LOOP;
 IF EXISTS(SELECT FROM sale s JOIN sale_line l ON l.sale_id=s.id JOIN lot t ON t.id=l.lot_id
   WHERE s.id=ANY(ids) AND (s.hold_until<=clock_timestamp() OR t.expires_at<=clock_timestamp()))
 THEN RAISE EXCEPTION 'plan changed'; END IF;
 INSERT INTO nearby_checkout VALUES(cart,o,u,req,signature,ids);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,'reserve','nearby_checkout',cart);
 RETURN jsonb_build_object('checkout',cart,'orders',ids);
END$$;

CREATE FUNCTION nearby_receipts(keys uuid[]) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT coalesce(jsonb_object_agg(s.id,jsonb_build_object('checkout',c.id,'area',p.area_name,
  'pack',a.pack_name,'size',l.pack_size,'unit',pr.base_unit)),'{}'::jsonb)
 FROM sale s JOIN nearby_checkout c ON c.id=s.checkout_id AND c.buyer=s.buyer_id AND s.id=ANY(c.orders)
 JOIN sale_line l ON l.sale_id=s.id JOIN offer a ON a.id=l.offer_id JOIN pickup p ON p.id=a.pickup_id
 JOIN lot t ON t.id=l.lot_id JOIN product pr ON pr.id=t.product_id
 WHERE s.id=ANY(keys) AND s.buyer_id=current_org() AND allowed(ARRAY['buyer','owner','manager'])
$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION nearby_plans(jsonb),nearby_reserve(jsonb),nearby_receipts(uuid[]) TO ifarm_runtime;
SET LOCAL search_path=public;
