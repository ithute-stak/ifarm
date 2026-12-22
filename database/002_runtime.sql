-- Install once as role administrator. Never give this group to end users.
BEGIN;
CREATE ROLE ifarm_runtime NOLOGIN NOSUPERUSER NOBYPASSRLS;
GRANT USAGE ON SCHEMA ifarm TO ifarm_runtime;
GRANT SELECT ON ifarm.district,ifarm.product,ifarm.supply_item TO ifarm_runtime;
GRANT EXECUTE ON FUNCTION ifarm.nearby(text,float8,float8,integer,integer),
ifarm.post_stock(uuid,uuid,text,numeric,timestamptz),
ifarm.hold_offer(uuid,integer,bigint,numeric,uuid,uuid),
ifarm.advance_sale(uuid,text),ifarm.allowed(text[]),ifarm.current_org() TO ifarm_runtime;
COMMIT;
