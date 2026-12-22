SET LOCAL search_path=ifarm,public;
ALTER TABLE cash_entry ADD COLUMN product_id uuid REFERENCES product;
CREATE INDEX cash_period ON cash_entry(org_id,farm_id,day);
CREATE TABLE farm_plan(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),org_id uuid NOT NULL,farm_id uuid NOT NULL,
 month_start date NOT NULL CHECK(extract(day FROM month_start)=1),
 opening bigint NOT NULL,expected bigint NOT NULL CHECK(expected>=0),budget bigint NOT NULL CHECK(budget>=0),
 revision int NOT NULL DEFAULT 1,UNIQUE(farm_id,month_start),
 FOREIGN KEY(org_id,farm_id) REFERENCES farm(org_id,id)
);
ALTER TABLE farm_plan ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER plan_change AFTER INSERT OR UPDATE ON farm_plan FOR EACH ROW EXECUTE FUNCTION record_change();
CREATE TABLE accounting_request(
 org_id uuid REFERENCES organisation, person uuid REFERENCES account, request_id uuid,
 payload jsonb NOT NULL,result uuid NOT NULL, PRIMARY KEY(org_id,person,request_id)
);
CREATE FUNCTION accounting_save(b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); req uuid:=(b->>'request_id')::uuid; prior accounting_request;
 f uuid:=(b->>'farm')::uuid; d date:=(b->>'day')::date; k uuid; item uuid; amount bigint;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 OR NOT EXISTS(SELECT FROM farm WHERE id=f AND org_id=o) THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,16));
 SELECT * INTO prior FROM accounting_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.payload<>b THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF b->>'action'='entry' THEN
  IF d>(now() AT TIME ZONE 'Africa/Maseru')::date THEN RAISE EXCEPTION 'future cash'; END IF;
  IF b->>'product' IS NOT NULL THEN
   SELECT id INTO item FROM product WHERE code=b->>'product';
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  END IF;
  amount:=(b->>'amount')::bigint;
  IF amount<=0 OR b->>'direction' NOT IN ('income','expense') THEN RAISE EXCEPTION 'denied'; END IF;
  INSERT INTO cash_entry(org_id,farm_id,category,day,signed_minor,currency,source_key,product_id)
  VALUES(o,f,b->>'category',d,CASE WHEN b->>'direction'='expense' THEN -amount ELSE amount END,'LSL',gen_random_uuid(),item)
  RETURNING id INTO k;
 ELSIF b->>'action'='plan' THEN
  IF (b->>'revision')::int=0 THEN
   INSERT INTO farm_plan(org_id,farm_id,month_start,opening,expected,budget)
   VALUES(o,f,d,(b->>'opening')::bigint,(b->>'expected')::bigint,(b->>'budget')::bigint)
   ON CONFLICT DO NOTHING RETURNING id INTO k;
  ELSE
   UPDATE farm_plan SET opening=(b->>'opening')::bigint,expected=(b->>'expected')::bigint,
   budget=(b->>'budget')::bigint,revision=revision+1
   WHERE farm_id=f AND org_id=o AND month_start=d AND revision=(b->>'revision')::int RETURNING id INTO k;
  END IF;
  IF k IS NULL THEN RAISE EXCEPTION 'stale plan'; END IF;
 ELSE RAISE EXCEPTION 'denied';
 END IF;
 INSERT INTO accounting_request VALUES(o,u,req,b,k);
 RETURN k;
END$$;

CREATE FUNCTION accounting_book(period_start date) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); today date:=(now() AT TIME ZONE 'Africa/Maseru')::date;
 first_day date:=coalesce(period_start,date_trunc('month',today)::date); stop_day date:=(first_day+interval '1 month')::date;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN (WITH cash AS (
 SELECT * FROM cash_entry WHERE org_id=o AND currency='LSL' AND day>=first_day AND day<stop_day
 ), totals AS (
 SELECT farm_id,sum(greatest(signed_minor,0)) income,-sum(least(signed_minor,0)) expenses,
 sum(signed_minor) net,-sum(CASE WHEN product_id IS NULL THEN least(signed_minor,0) ELSE 0 END) unassigned
 FROM cash GROUP BY farm_id
 ), output AS (
 SELECT t.farm_id,r.product_id,sum(r.usable) units FROM production_run r JOIN site t ON t.id=r.site_id
 WHERE r.org_id=o AND r.day>=first_day AND r.day<stop_day GROUP BY t.farm_id,r.product_id
 ), costs AS (
 SELECT farm_id,product_id,-sum(signed_minor) cost FROM cash WHERE signed_minor<0 AND product_id IS NOT NULL GROUP BY farm_id,product_id
 ), collected AS (
 SELECT t.farm_id,s.id,x.group_id,sum(l.total_minor) gross FROM sale s JOIN sale_line l ON s.id=l.sale_id
 JOIN lot a ON a.id=l.lot_id JOIN site t ON t.id=a.site_id LEFT JOIN coop_purchase x ON x.sale_id=s.id
 WHERE s.org_id=o AND s.state='collected' AND s.currency='LSL'
 AND s.collected_at>=first_day::timestamp AT TIME ZONE 'Africa/Maseru'
 AND s.collected_at<stop_day::timestamp AT TIME ZONE 'Africa/Maseru' GROUP BY t.farm_id,s.id,x.group_id
 )
 SELECT jsonb_build_object('today',today,'month',first_day,
 'products',ARRAY(SELECT jsonb_build_object('code',code,'name',name) FROM product ORDER BY name),
 'farms',ARRAY(SELECT jsonb_build_object('id',f.id,'name',f.name,'income',coalesce(t.income,0),'expenses',coalesce(t.expenses,0),
 'net',coalesce(t.net,0),'unassigned',coalesce(t.unassigned,0),
 'collected',coalesce((SELECT sum(gross) FROM collected WHERE farm_id=f.id),0),
 'cooperative',coalesce((SELECT sum(gross) FROM collected WHERE farm_id=f.id AND group_id IS NOT NULL),0),
 'plan',CASE WHEN b.id IS NOT NULL THEN jsonb_build_object('opening',b.opening,'expected',b.expected,'budget',b.budget,
 'revision',b.revision,'projected',b.opening+b.expected-b.budget,'balance',b.opening+coalesce(t.net,0),
 'remaining',b.budget-coalesce(t.expenses,0)) END,
 'categories',ARRAY(SELECT jsonb_build_object('name',category,'income',sum(greatest(signed_minor,0)),'expenses',-sum(least(signed_minor,0)))
 FROM cash WHERE farm_id=f.id GROUP BY category ORDER BY category),
 'costs',ARRAY(SELECT jsonb_build_object('name',p.name,'unit',p.base_unit,'units',r.units,'cost',c.cost,
 'perUnit',round(c.cost/nullif(r.units,0),2))
 FROM costs c FULL JOIN output r USING(farm_id,product_id) JOIN product p ON p.id=coalesce(c.product_id,r.product_id)
 WHERE coalesce(c.farm_id,r.farm_id)=f.id ORDER BY p.name),
 'entries',ARRAY(SELECT jsonb_build_object('id',a.id,'day',a.day,'category',a.category,'amount',a.signed_minor,'product',p.name)
 FROM cash a LEFT JOIN product p ON p.id=a.product_id WHERE a.farm_id=f.id ORDER BY a.day DESC,a.created_at DESC,a.id LIMIT 100))
 FROM farm f LEFT JOIN totals t ON t.farm_id=f.id LEFT JOIN farm_plan b ON b.farm_id=f.id AND b.month_start=first_day
 WHERE f.org_id=o ORDER BY f.name),
 'groups',ARRAY(SELECT jsonb_build_object('name',g.title,'orders',count(DISTINCT s.id),'gross',coalesce(sum(l.total_minor),0))
 FROM coop_group g LEFT JOIN coop_purchase x ON x.group_id=g.id
 LEFT JOIN sale s ON s.id=x.sale_id AND s.state='collected' AND s.currency='LSL'
 AND s.collected_at>=first_day::timestamp AT TIME ZONE 'Africa/Maseru'
 AND s.collected_at<stop_day::timestamp AT TIME ZONE 'Africa/Maseru'
 LEFT JOIN sale_line l ON l.sale_id=s.id
 WHERE g.host=o AND allowed(ARRAY['owner']) GROUP BY g.id,g.title)));
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION accounting_book(date),accounting_save(jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
