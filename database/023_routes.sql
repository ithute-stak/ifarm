SET LOCAL search_path=ifarm,public;
ALTER TABLE pickup ADD COLUMN map_visible boolean NOT NULL DEFAULT false,
 ADD COLUMN map_revision integer NOT NULL DEFAULT 0;

CREATE FUNCTION pickup_settings() RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,public,pg_temp AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'site',s.name,'area',p.area_name,
 'visible',p.map_visible,'revision',p.map_revision,'lon',ST_X(p.centre::geometry),
 'lat',ST_Y(p.centre::geometry)) ORDER BY s.name,p.id),'[]'::jsonb)
 FROM pickup p JOIN site s ON s.id=p.site_id
 WHERE p.org_id=current_org() AND allowed(ARRAY['owner'])
$$;

CREATE FUNCTION pickup_visibility(k uuid,expected int,visible boolean) RETURNS int LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE rev int;
BEGIN
 IF NOT allowed(ARRAY['owner']) OR NOT EXISTS(SELECT FROM pickup WHERE id=k AND org_id=current_org())
 THEN RAISE EXCEPTION 'denied'; END IF;
 UPDATE pickup SET map_visible=visible,map_revision=map_revision+1
 WHERE id=k AND org_id=current_org() AND map_revision=expected RETURNING map_revision INTO rev;
 IF NOT FOUND THEN RAISE EXCEPTION 'stale map'; END IF;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id)
 VALUES(current_org(),actor(),CASE WHEN visible THEN 'publish_pin' ELSE 'hide_pin' END,'pickup',k);
 RETURN rev;
END$$;

-- The optional offer filter is for a selected plan. The overview also shows
-- partial offers so that a buyer can discover smaller nearby suppliers.
CREATE FUNCTION market_pins(b jsonb,chosen uuid[]) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,public,pg_temp AS $$
DECLARE origin geography:=ST_SetSRID(ST_MakePoint((b->>'lon')::float8,(b->>'lat')::float8),4326)::geography;
 radius_m integer:=(b->>'metres')::integer;
BEGIN
 IF NOT allowed(ARRAY['owner','manager','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
 IF radius_m NOT BETWEEN 1 AND 300000 OR cardinality(chosen)>50 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(pin ORDER BY distance,offer_id),'[]'::jsonb) FROM (
 SELECT a.id AS offer_id,ST_Distance(a.centre,origin) AS distance,
 jsonb_build_object('offer',a.id,'area',a.area_name,'lat',ST_Y(a.centre::geometry),'lon',ST_X(a.centre::geometry),
 'pack',a.pack_name,'size',a.pack_size,'unit',p.base_unit,'available',a.packs,'price',a.price_minor) pin
 FROM available a JOIN product p ON p.id=a.product_id JOIN pickup t ON t.id=a.pickup_id
 WHERE t.map_visible AND p.code=b->>'product' AND a.org_id<>current_org()
 AND a.currency='LSL' AND a.price_minor>0 AND a.packs>0 AND ST_DWithin(a.centre,origin,radius_m)
 AND (chosen IS NULL OR a.id=ANY(chosen))
 ORDER BY distance,a.id LIMIT 100) matches);
END$$;

-- After reservation the offer can be sold out. Check the buyer's confirmed
-- order and current publication choice directly, without consulting stock.
CREATE FUNCTION confirmed_pins(keys uuid[]) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,public,pg_temp AS $$
 SELECT coalesce(jsonb_object_agg(s.id,jsonb_build_object('area',p.area_name,
 'lat',ST_Y(p.centre::geometry),'lon',ST_X(p.centre::geometry))),'{}'::jsonb)
 FROM sale s JOIN sale_line l ON l.sale_id=s.id JOIN offer a ON a.id=l.offer_id
 JOIN pickup p ON p.id=a.pickup_id JOIN organisation o ON o.id=s.org_id
 WHERE s.id=ANY(keys) AND s.buyer_id=current_org() AND s.state='confirmed'
 AND allowed(ARRAY['owner','manager','buyer']) AND p.map_visible AND o.active
$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION pickup_settings(),pickup_visibility(uuid,int,boolean),market_pins(jsonb,uuid[]),confirmed_pins(uuid[]) TO ifarm_runtime;
SET LOCAL search_path=public;
