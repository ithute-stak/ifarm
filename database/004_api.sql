SET LOCAL search_path=ifarm,public;
CREATE TABLE access_pass (
 digest bytea PRIMARY KEY, actor_id uuid NOT NULL, org_id uuid NOT NULL, role_code text NOT NULL,
 expires_at timestamptz NOT NULL, revoked_at timestamptz,
 FOREIGN KEY (org_id,actor_id,role_code) REFERENCES membership(org_id,account_id,role_code)
);
CREATE FUNCTION authenticate(token_hash bytea) RETURNS TABLE(person uuid,tenant uuid)
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT a.actor_id,a.org_id FROM access_pass a JOIN membership m ON
 (a.org_id,a.actor_id,a.role_code)=(m.org_id,m.account_id,m.role_code)
 JOIN account u ON u.id=a.actor_id JOIN organisation o ON o.id=a.org_id
 WHERE a.digest=token_hash AND a.expires_at>now() AND a.revoked_at IS NULL
 AND m.revoked_at IS NULL AND u.enabled AND o.active
$$;
CREATE FUNCTION register_site(farm_name text,village_name text,district_name text,lon float8,lat float8,meeting text,mlon float8,mlat float8)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,public,pg_temp AS $$
DECLARE f uuid; s uuid; o uuid:=current_org();
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) THEN RAISE EXCEPTION 'denied'; END IF;
 INSERT INTO farm(org_id,name,district_id,village) SELECT o,farm_name,id,village_name FROM district WHERE country='LS' AND name=district_name RETURNING id INTO f;
 IF f IS NULL THEN RAISE EXCEPTION 'unknown district'; END IF;
 INSERT INTO site(org_id,farm_id,name,position) VALUES(o,f,farm_name,ST_SetSRID(ST_MakePoint(lon,lat),4326)) RETURNING id INTO s;
 INSERT INTO pickup(org_id,site_id,area_name,centre) VALUES(o,s,meeting,ST_SetSRID(ST_MakePoint(mlon,mlat),4326));
 RETURN s;
END$$;
CREATE FUNCTION start_lot(s uuid,code_in text,batch text,pack text,size_in numeric,price bigint,until_at timestamptz)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE l uuid; o uuid:=current_org(); p uuid;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) THEN RAISE EXCEPTION 'denied'; END IF;
 SELECT id INTO p FROM pickup WHERE site_id=s AND org_id=o ORDER BY created_at LIMIT 1;
 IF p IS NULL OR until_at<=now() OR NOT EXISTS(SELECT FROM product WHERE code=code_in AND (base_unit<>'each' OR size_in=trunc(size_in))) THEN RAISE EXCEPTION 'invalid lot'; END IF;
 INSERT INTO lot(org_id,site_id,product_id,code,status) SELECT o,s,id,batch,'released' FROM product WHERE code=code_in RETURNING id INTO l;
 INSERT INTO offer(org_id,lot_id,pickup_id,pack_name,pack_size,price_minor,currency,valid_until)
 VALUES(o,l,p,pack,size_in,price,'LSL',until_at);
 RETURN l;
END$$;
CREATE FUNCTION add_forecast(s uuid,field_name text,area numeric,crop text,variety_in text,planted_on date,amount_in numeric,first_day date,last_day date)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE f uuid; cycle uuid; result uuid; o uuid:=current_org();
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR first_day<planted_on THEN RAISE EXCEPTION 'denied'; END IF;
 INSERT INTO field(org_id,site_id,name,area_ha,estimated) VALUES(o,s,field_name,area,true) RETURNING id INTO f;
 INSERT INTO season(org_id,field_id,product_id,variety,planted) SELECT o,f,id,variety_in,planted_on FROM product WHERE code=crop AND category IN ('grain','vegetable') RETURNING id INTO cycle;
 IF cycle IS NULL THEN RAISE EXCEPTION 'unknown crop'; END IF;
 INSERT INTO forecast(org_id,season_id,amount,available_from,available_to,method) VALUES(o,cycle,amount_in,first_day,last_day,'farmer estimate') RETURNING id INTO result;
 RETURN result;
END$$;
CREATE FUNCTION workspace() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); mgr boolean:=allowed(ARRAY['manager','owner']);
BEGIN
 IF NOT allowed(NULL) THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
 'name',(SELECT name FROM organisation WHERE id=o),'manager',mgr,
 'sites',ARRAY(SELECT jsonb_build_object('id',s.id,'name',s.name,'village',f.village) FROM site s JOIN farm f ON f.id=s.farm_id WHERE s.org_id=o AND mgr ORDER BY s.created_at),
 'lots',ARRAY(SELECT jsonb_build_object('id',l.id,'batch',l.code,'product',p.code,'unit',p.base_unit,'free',free_units(l.id),'reserved',reserved(l.id),'site',s.name,'available_packs',coalesce(a.packs,0))
 FROM lot l JOIN site s ON s.id=l.site_id JOIN product p ON p.id=l.product_id LEFT JOIN available a ON a.lot_id=l.id WHERE l.org_id=o AND mgr ORDER BY l.created_at DESC),
 'forecasts',ARRAY(SELECT jsonb_build_object('id',r.id,'field',f.name,'product',p.code,'unit',p.base_unit,'amount',r.amount,'start',r.available_from,'end',r.available_to)
 FROM forecast r JOIN season c ON r.season_id=c.id JOIN field f ON c.field_id=f.id JOIN product p ON p.id=c.product_id WHERE r.org_id=o AND mgr),
 'orders',ARRAY(SELECT jsonb_build_object('id',s.id,'side',CASE WHEN s.org_id=o THEN 'seller' ELSE 'buyer' END,'packs',l.packs,'product',p.code,'total_minor',l.total_minor,'currency',s.currency,'until',s.hold_until,'state',CASE WHEN s.state='held' AND s.hold_until<=statement_timestamp() THEN 'expired' ELSE s.state END)
 FROM sale s JOIN sale_line l ON l.sale_id=s.id JOIN lot t ON t.id=l.lot_id JOIN product p ON p.id=t.product_id
 WHERE (s.org_id=o AND mgr) OR (s.buyer_id=o AND allowed(ARRAY['owner','buyer','manager'])) ORDER BY s.created_at DESC LIMIT 100));
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION authenticate(bytea),register_site(text,text,text,float8,float8,text,float8,float8),start_lot(uuid,text,text,text,numeric,bigint,timestamptz),add_forecast(uuid,text,numeric,text,text,date,numeric,date,date),workspace() TO ifarm_runtime;
SET LOCAL search_path=public;
