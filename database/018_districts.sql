SET LOCAL search_path=ifarm,public;
-- Voluntary weekly quantities, independent of orders and production permission.
CREATE TABLE district_report(
 id uuid PRIMARY KEY,org_id uuid NOT NULL REFERENCES organisation,consent_id uuid UNIQUE NOT NULL REFERENCES consent,
 district_id uuid NOT NULL REFERENCES district,product_id uuid NOT NULL REFERENCES product,
 week_start date NOT NULL CHECK(extract(isodow FROM week_start)=1),
 side text NOT NULL CHECK(side IN ('owner','buyer')),amount qty NOT NULL CHECK(amount<=100000000),
 price_minor bigint CHECK(price_minor BETWEEN 1 AND 100000000),
 CHECK((side='owner')=(price_minor IS NOT NULL)),UNIQUE(org_id,product_id,week_start)
);
CREATE INDEX ON district_report(week_start,district_id,product_id);
CREATE VIEW district_active AS
 SELECT r.* FROM district_report r JOIN consent c ON c.id=r.consent_id AND r.org_id=c.org_id
 JOIN rit_study s ON s.org_id=c.recipient_id JOIN organisation o ON o.id=c.org_id
 JOIN membership m ON m.org_id=c.org_id AND m.account_id=c.account_id AND m.role_code=r.side
 JOIN account a ON a.id=c.account_id
 WHERE o.active AND a.enabled AND m.revoked_at IS NULL AND c.revoked_at IS NULL
 AND c.expires_at>statement_timestamp() AND c.purpose='market:'||r.id AND c.policy_version='market-v1'
 AND s.review_date>=(now() AT TIME ZONE 'Africa/Maseru')::date;
CREATE TABLE district_release(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),district_id uuid NOT NULL REFERENCES district,
 product_id uuid NOT NULL REFERENCES product,week_start date NOT NULL,
 reports uuid[] NOT NULL,offered numeric NOT NULL,wanted numeric NOT NULL,median_minor numeric NOT NULL,
 sellers integer NOT NULL CHECK(sellers>=5),buyers integer NOT NULL CHECK(buyers>=5),
 reviewer uuid NOT NULL REFERENCES account,released_at timestamptz NOT NULL DEFAULT now(),retired_at timestamptz,
 UNIQUE(district_id,product_id,week_start)
);
-- Only a privileged operator may review and freeze one unchanging cohort per cell.
CREATE VIEW district_candidates AS
 SELECT district_id,product_id,week_start,array_agg(id ORDER BY id) reports,
 sum(amount) FILTER(WHERE side='owner') offered,sum(amount) FILTER(WHERE side='buyer') wanted,
 percentile_cont(0.5) WITHIN GROUP(ORDER BY price_minor) median_minor,
 count(*) FILTER(WHERE side='owner') sellers,count(*) FILTER(WHERE side='buyer') buyers
 FROM district_active GROUP BY district_id,product_id,week_start
 HAVING count(*) FILTER(WHERE side='owner')>=5 AND count(*) FILTER(WHERE side='buyer')>=5
 AND max(amount) FILTER(WHERE side='owner')<=0.4*sum(amount) FILTER(WHERE side='owner')
 AND max(amount) FILTER(WHERE side='buyer')<=0.4*sum(amount) FILTER(WHERE side='buyer');
CREATE FUNCTION district_publish(area uuid,item uuid,week_of date,person uuid,expected uuid[]) RETURNS uuid
LANGUAGE plpgsql SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE k uuid;
BEGIN
 INSERT INTO district_release(district_id,product_id,week_start,reports,offered,wanted,median_minor,sellers,buyers,reviewer)
 SELECT area,item,week_of,v.reports,v.offered,v.wanted,v.median_minor,v.sellers,v.buyers,person
 FROM district_candidates v WHERE v.district_id=area AND v.product_id=item AND v.week_start=week_of
 AND v.reports=expected AND EXISTS(SELECT FROM account WHERE id=person AND enabled)
 AND NOT EXISTS(SELECT FROM district_report r JOIN membership m ON m.org_id=r.org_id
 WHERE r.id=ANY(v.reports) AND m.account_id=person AND m.revoked_at IS NULL)
 ON CONFLICT DO NOTHING RETURNING id INTO k;
 IF NOT FOUND THEN RAISE EXCEPTION 'review rejected'; END IF;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) SELECT org_id,person,'release','district_release',k FROM rit_study;
 RETURN k;
END$$;
CREATE FUNCTION district_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); latest date:=date_trunc('week',now() AT TIME ZONE 'Africa/Maseru')::date-7;
BEGIN
 IF NOT allowed(ARRAY['owner','buyer','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object('latest',latest,'productionAllowed',allowed(ARRAY['owner','manager']),
 'side',CASE WHEN allowed(ARRAY['owner']) THEN 'owner' WHEN allowed(ARRAY['buyer']) THEN 'buyer' END,
 'districts',ARRAY(SELECT name FROM district WHERE country='LS' ORDER BY name),
 'products',ARRAY(SELECT jsonb_build_object('code',code,'name',name,'unit',base_unit) FROM product ORDER BY name),
 'production',ARRAY(SELECT jsonb_build_object('district',d.name,'code',p.code,'week',w.week_start,'usable',w.usable,
 'contributors',cardinality(w.consent_ids)) FROM rit_valid w JOIN product p ON p.id=w.product_id JOIN district d ON d.id=w.district_id
 WHERE allowed(ARRAY['owner','manager']) AND w.released_at IS NOT NULL AND w.week_start BETWEEN latest-21 AND latest),
 'market',ARRAY(SELECT jsonb_build_object('district',d.name,'code',p.code,'week',w.week_start,'offered',w.offered,
 'wanted',w.wanted,'gap',greatest(w.wanted-w.offered,0),'price',w.median_minor/100,'sellers',w.sellers,'buyers',w.buyers)
 FROM district_release w JOIN product p ON p.id=w.product_id JOIN district d ON d.id=w.district_id
 WHERE w.retired_at IS NULL AND w.week_start BETWEEN latest-21 AND latest
 AND (SELECT count(*) FROM district_active r WHERE r.id=ANY(w.reports))=cardinality(w.reports)),
 'mine',ARRAY(SELECT jsonb_build_object('id',r.id,'district',d.name,'code',p.code,'week',r.week_start,'amount',r.amount,
 'price',r.price_minor::numeric/100,'active',a.id IS NOT NULL)
 FROM district_report r JOIN product p ON p.id=r.product_id JOIN district d ON d.id=r.district_id
 JOIN consent c ON c.id=r.consent_id LEFT JOIN district_active a ON a.id=r.id
 WHERE r.org_id=o AND c.account_id=u AND r.week_start BETWEEN latest-21 AND latest ORDER BY r.week_start DESC));
END$$;
CREATE FUNCTION district_save(b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); latest date:=date_trunc('week',now() AT TIME ZONE 'Africa/Maseru')::date-7;
 k uuid; c uuid; s study; role_name text; item product; area uuid; n numeric;
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 IF b->>'action'='withdraw' THEN
  k:=(b->>'report')::uuid;
  UPDATE consent SET revoked_at=now() WHERE org_id=o AND account_id=u AND revoked_at IS NULL
  AND id=(SELECT consent_id FROM district_report WHERE id=k AND org_id=o);
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 ELSIF b->>'action'='report' THEN
  role_name:=CASE WHEN allowed(ARRAY['owner']) THEN 'owner' ELSE 'buyer' END;
  SELECT * INTO s FROM rit_study;
  SELECT * INTO item FROM product WHERE code=b->>'code';
  SELECT id INTO area FROM district WHERE country='LS' AND name=b->>'district';
  n:=(b->>'amount')::numeric;
  IF area IS NULL OR item.id IS NULL OR b->'consent' IS DISTINCT FROM 'true'::jsonb
  OR (b->>'week')::date IS DISTINCT FROM latest OR s.review_date<(now() AT TIME ZONE 'Africa/Maseru')::date
  OR (item.base_unit IN ('each','bale') AND n<>trunc(n)) OR (role_name='owner')<>((b->>'price_minor') IS NOT NULL)
  THEN RAISE EXCEPTION 'denied'; END IF;
  k:=gen_random_uuid();
  INSERT INTO consent(org_id,account_id,recipient_id,purpose,policy_version,expires_at)
  VALUES(o,u,s.org_id,'market:'||k,'market-v1',least((latest+35)::timestamp AT TIME ZONE 'Africa/Maseru',
  (s.review_date+1)::timestamp AT TIME ZONE 'Africa/Maseru')) RETURNING id INTO c;
  INSERT INTO district_report VALUES(k,o,c,area,item.id,latest,role_name,n,(b->>'price_minor')::bigint);
 ELSE RAISE EXCEPTION 'denied';
 END IF;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,b->>'action','district_report',k);
 RETURN k;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION district_book(),district_save(jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
