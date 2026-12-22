SET LOCAL search_path=ifarm,public;

-- A registered owner workspace coordinates one group. Members retain their own stock.
CREATE TABLE coop_group (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), host uuid UNIQUE NOT NULL REFERENCES organisation,
 title label NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX coop_title ON coop_group(lower(title));
CREATE TABLE coop_application (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), group_id uuid NOT NULL REFERENCES coop_group,
 applicant uuid NOT NULL REFERENCES organisation, UNIQUE(group_id,applicant)
);
CREATE UNIQUE INDEX coop_current ON cooperative_member(org_id,member_org_id) WHERE ended IS NULL;
CREATE VIEW coop_participant AS
 SELECT g.id AS group_id,g.host AS member FROM coop_group g JOIN organisation o ON o.id=g.host WHERE o.active
 UNION ALL
 SELECT g.id,m.member_org_id FROM coop_group g JOIN cooperative_member m ON m.org_id=g.host
 JOIN organisation a ON a.id=g.host JOIN organisation b ON b.id=m.member_org_id
 WHERE m.ended IS NULL AND a.active AND b.active;

CREATE TABLE coop_share (
 offer_id uuid PRIMARY KEY REFERENCES offer, group_id uuid NOT NULL REFERENCES coop_group
);
CREATE TABLE coop_round (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), group_id uuid NOT NULL REFERENCES coop_group,
 item label NOT NULL, unit label NOT NULL, deadline date NOT NULL,
 closed_at timestamptz, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE coop_pledge (
 round_id uuid REFERENCES coop_round, member uuid REFERENCES organisation,
 amount integer NOT NULL CHECK(amount BETWEEN 1 AND 1000000), PRIMARY KEY(round_id,member)
);
CREATE TABLE coop_request (
 org_id uuid REFERENCES organisation, person uuid REFERENCES account, request_id uuid,
 fingerprint text NOT NULL, result jsonb NOT NULL, PRIMARY KEY(org_id,person,request_id)
);
CREATE TABLE coop_purchase (
 sale_id uuid PRIMARY KEY REFERENCES sale, group_id uuid NOT NULL REFERENCES coop_group
);
CREATE VIEW coop_market AS
 SELECT x.group_id,a.id,a.org_id,a.product_id,p.name AS product,p.base_unit,a.pack_name,a.pack_size,a.price_minor,
 a.area_name,a.packs FROM coop_share x JOIN available a ON a.id=x.offer_id
 JOIN product p ON p.id=a.product_id JOIN coop_participant m ON m.group_id=x.group_id AND m.member=a.org_id
 WHERE a.currency='LSL' AND a.packs>0;

CREATE FUNCTION coop_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); owner_access boolean:=allowed(ARRAY['owner']);
BEGIN
 IF NOT allowed(ARRAY['owner','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object('owner',owner_access,'today',(now() AT TIME ZONE 'Africa/Maseru')::date,
 'groups',ARRAY(SELECT jsonb_build_object('id',g.id,'title',g.title,'host',g.host=o,
 'member',EXISTS(SELECT FROM coop_participant WHERE member=o AND group_id=g.id),
 'pending',EXISTS(SELECT FROM coop_application WHERE group_id=g.id AND applicant=o),
 'count',(SELECT count(*) FROM coop_participant WHERE group_id=g.id),
 'requests',ARRAY(SELECT jsonb_build_object('id',a.id,'name',t.name)
 FROM coop_application a JOIN organisation t ON t.id=a.applicant WHERE a.group_id=g.id AND g.host=o))
 FROM coop_group g JOIN organisation h ON h.id=g.host WHERE h.active ORDER BY g.title),
 'offers',ARRAY(SELECT jsonb_build_object('id',a.id,'product',p.name,'batch',l.code,
 'available',coalesce(v.packs,0),'group',x.group_id,'pack',a.pack_name,'price',a.price_minor,'size',a.pack_size,'unit',p.base_unit)
 FROM offer a JOIN lot l ON l.id=a.lot_id JOIN product p ON p.id=l.product_id
 LEFT JOIN available v ON v.id=a.id LEFT JOIN coop_share x ON x.offer_id=a.id
 WHERE a.org_id=o AND owner_access AND (v.packs>0 OR x.offer_id IS NOT NULL) ORDER BY l.code),
 'market',ARRAY(SELECT jsonb_build_object('group',a.group_id,'id',a.id,'product',a.product,
 'unit',a.base_unit,'pack',a.pack_name,'size',a.pack_size,'price',a.price_minor,'area',a.area_name,'available',a.packs)
 FROM coop_market a WHERE a.org_id<>o ORDER BY a.product,a.price_minor,a.area_name,a.id),
 'rounds',ARRAY(SELECT jsonb_build_object('id',r.id,'group',r.group_id,'item',r.item,'unit',r.unit,
 'deadline',r.deadline,'closed',r.closed_at IS NOT NULL,'mine',coalesce(sum(t.amount) FILTER(WHERE t.member=o),0),
 'total',coalesce(sum(t.amount),0),'contributors',count(t.member))
 FROM coop_round r JOIN coop_participant m ON m.group_id=r.group_id AND m.member=o
 LEFT JOIN coop_pledge t ON t.round_id=r.id GROUP BY r.id ORDER BY r.created_at DESC),
 'orders',ARRAY(SELECT jsonb_build_object('group',cp.group_id,'cart',s.checkout_id,'order',s.id,'area',p.area_name,
 'packs',ln.packs,'pack',f.pack_name,'product',pr.name,'total',ln.total_minor,'until',s.hold_until,
 'state',CASE WHEN s.state='held' AND s.hold_until<=now() THEN 'expired' ELSE s.state END)
 FROM coop_purchase cp JOIN sale s ON s.id=cp.sale_id JOIN sale_line ln ON ln.sale_id=s.id
 JOIN offer f ON f.id=ln.offer_id JOIN pickup p ON p.id=f.pickup_id JOIN lot l ON l.id=ln.lot_id
 JOIN product pr ON pr.id=l.product_id WHERE s.buyer_id=o ORDER BY s.created_at DESC,s.checkout_id,s.id));
END$$;

CREATE FUNCTION coop_action(req uuid,hash_in text,b jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); op text:=b->>'action'; prior coop_request;
 today date:=(now() AT TIME ZONE 'Africa/Maseru')::date; g coop_group; k uuid; applicant_org uuid;
 member_ok boolean; a coop_market; line jsonb; r coop_round; n integer:=(b->>'amount')::integer;
 cart uuid:=gen_random_uuid(); orders uuid[]:='{}'; result jsonb; first_item record;
BEGIN
 IF NOT allowed(ARRAY['owner']) AND NOT (op='checkout' AND allowed(ARRAY['buyer'])) THEN RAISE EXCEPTION 'denied'; END IF;
 IF NOT EXISTS(SELECT FROM login_profile WHERE person=u) THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,10));
 SELECT * INTO prior FROM coop_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op='create' THEN
  INSERT INTO coop_group(host,title) VALUES(o,b->>'title') RETURNING id INTO k;
 ELSE
  SELECT * INTO g FROM coop_group WHERE id=(b->>'group')::uuid FOR UPDATE;
  IF NOT FOUND OR NOT EXISTS(SELECT FROM organisation WHERE id=g.host AND active) THEN RAISE EXCEPTION 'denied'; END IF;
  SELECT EXISTS(SELECT FROM coop_participant WHERE member=o AND group_id=g.id) INTO member_ok;
  k:=g.id;
  IF op='apply' AND NOT member_ok THEN
   INSERT INTO coop_application(group_id,applicant) VALUES(g.id,o) RETURNING id INTO k;
  ELSIF op IN ('accept','decline') AND g.host=o THEN
   DELETE FROM coop_application WHERE group_id=g.id AND id=(b->>'application')::uuid RETURNING applicant INTO applicant_org;
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
   IF op='accept' THEN
    INSERT INTO cooperative_member(org_id,member_org_id,joined) VALUES(o,applicant_org,today) RETURNING id INTO k;
   END IF;
  ELSIF op='leave' AND g.host<>o THEN
   DELETE FROM coop_application WHERE group_id=g.id AND applicant=o;
   UPDATE cooperative_member SET ended=today WHERE org_id=g.host AND member_org_id=o AND ended IS NULL;
   DELETE FROM coop_share x USING offer f WHERE x.offer_id=f.id AND f.org_id=o AND x.group_id=g.id;
   DELETE FROM coop_pledge t USING coop_round z WHERE t.round_id=z.id AND t.member=o AND z.group_id=g.id
   AND z.closed_at IS NULL AND z.deadline>=today;
  ELSIF op IN ('share','unshare') AND member_ok THEN
   k:=(b->>'offer')::uuid;
   PERFORM FROM offer WHERE id=k AND org_id=o FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
   IF op='share' THEN
    IF NOT EXISTS(SELECT FROM available WHERE id=k AND packs>0 AND currency='LSL') THEN RAISE EXCEPTION 'offer unavailable'; END IF;
    INSERT INTO coop_share VALUES(k,g.id);
   ELSE DELETE FROM coop_share WHERE offer_id=k AND group_id=g.id;
   END IF;
  ELSIF op='open' AND g.host=o THEN
   IF (b->>'deadline')::date<today THEN RAISE EXCEPTION 'past deadline' USING ERRCODE='22023'; END IF;
   INSERT INTO coop_round(group_id,item,unit,deadline) VALUES(g.id,b->>'item',b->>'unit',(b->>'deadline')::date) RETURNING id INTO k;
  ELSIF op IN ('pledge','close') AND member_ok THEN
   SELECT * INTO r FROM coop_round WHERE id=(b->>'round')::uuid AND group_id=g.id FOR UPDATE;
   IF NOT FOUND OR r.closed_at IS NOT NULL THEN RAISE EXCEPTION 'round closed'; END IF;
   k:=r.id;
   IF op='close' AND g.host=o THEN
    UPDATE coop_round SET closed_at=now() WHERE id=k;
   ELSIF op='pledge' THEN
    IF r.deadline<today THEN RAISE EXCEPTION 'round closed'; END IF;
    IF n=0 THEN DELETE FROM coop_pledge WHERE round_id=k AND member=o;
    ELSE INSERT INTO coop_pledge VALUES(k,o,n) ON CONFLICT(round_id,member) DO UPDATE SET amount=excluded.amount;
    END IF;
   ELSE RAISE EXCEPTION 'denied';
   END IF;
  ELSIF op='checkout' THEN
   -- Lock in a consistent order. Each hold uses the same stock ledger as the regular market.
   FOR line IN SELECT value FROM jsonb_array_elements(b->'lines') ORDER BY value->>'offer' LOOP
    SELECT * INTO a FROM coop_market WHERE group_id=g.id AND id=(line->>'offer')::uuid AND org_id<>o;
    IF NOT FOUND THEN RAISE EXCEPTION 'offer unavailable'; END IF;
    IF cardinality(orders)=0 THEN
     SELECT a.product_id AS product,a.pack_name AS pack,a.pack_size AS size,a.base_unit AS unit INTO first_item;
    ELSIF (a.product_id,a.pack_name,a.pack_size,a.base_unit) IS DISTINCT FROM (first_item.product,first_item.pack,first_item.size,first_item.unit)
    THEN RAISE EXCEPTION 'mixed packs'; END IF;
    k:=hold_offer(a.id,(line->>'packs')::integer,(line->>'price')::bigint,(line->>'size')::numeric,gen_random_uuid(),cart);
    INSERT INTO coop_purchase VALUES(k,g.id);
    orders:=array_append(orders,k);
   END LOOP;
   k:=cart;
  ELSE RAISE EXCEPTION 'denied';
  END IF;
 END IF;
 result:=jsonb_build_object('id',k,'orders',orders);
 INSERT INTO coop_request VALUES(o,u,req,hash_in,result);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,'cooperative',k);
 RETURN result;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION coop_book(),coop_action(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
