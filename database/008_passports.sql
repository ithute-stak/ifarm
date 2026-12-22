SET LOCAL search_path=ifarm,public;

-- The small pilot stores only re-encoded thumbnails, never uploaded originals.
CREATE TABLE animal_photo (
 animal_id uuid PRIMARY KEY REFERENCES animal,
 jpeg bytea NOT NULL CHECK(octet_length(jpeg) BETWEEN 1 AND 500000),
 recorded_by uuid NOT NULL REFERENCES account, recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE passport_request (
 org_id uuid NOT NULL REFERENCES organisation, actor_id uuid NOT NULL REFERENCES account,
 request_id uuid NOT NULL, fingerprint text NOT NULL, result jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(org_id,request_id)
);
ALTER TABLE transfer ADD COLUMN listing_id uuid UNIQUE REFERENCES animal_listing,
 ADD COLUMN agreed_minor money_minor, ADD COLUMN cancelled_at timestamptz,
 ADD COLUMN seller_actor uuid REFERENCES account, ADD COLUMN buyer_actor uuid REFERENCES account;
CREATE UNIQUE INDEX active_passport_transfer ON transfer(animal_id)
 WHERE listing_id IS NOT NULL AND completed_at IS NULL AND cancelled_at IS NULL;
CREATE UNIQUE INDEX timed_listing ON auction(animal_listing_id);
CREATE INDEX ON bid(auction_id,amount_minor DESC);
CREATE INDEX ON animal_flag(animal_id) WHERE closed_at IS NULL;
CREATE INDEX ON animal_event(animal_id,event_date DESC);
CREATE INDEX ON ownership(owner_id) WHERE ends_at IS NULL;

CREATE FUNCTION passport_owner(k uuid) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT allowed(ARRAY['owner','manager','buyer']) AND EXISTS(
 SELECT FROM ownership WHERE animal_id=k AND owner_id=current_org() AND ends_at IS NULL)
$$;
CREATE FUNCTION passport_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org();
BEGIN
 IF NOT allowed(ARRAY['owner','manager','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
 'animals',ARRAY(SELECT jsonb_build_object('id',a.id,'number',a.passport_no,'species',a.species,'breed',a.breed,
 'tags',ARRAY(SELECT tag FROM animal_tag WHERE animal_id=a.id AND retired_at IS NULL),
 'blocked',EXISTS(SELECT FROM animal_flag WHERE animal_id=a.id AND closed_at IS NULL))
 FROM animal a JOIN ownership h ON h.animal_id=a.id WHERE h.owner_id=o AND h.ends_at IS NULL ORDER BY a.created_at DESC),
 'offers',ARRAY(SELECT jsonb_build_object('id',l.id,'animal',a.id,'number',a.passport_no,'species',a.species,'breed',a.breed,
 'mine',l.seller_id=o,'price',l.asking_minor,'closes',u.closes_at,'step',u.step_minor,
 'high',(SELECT max(amount_minor) FROM bid WHERE auction_id=u.id),
 'weight',(SELECT weight_kg FROM animal_event WHERE animal_id=a.id AND kind='weight' ORDER BY event_date DESC,created_at DESC LIMIT 1))
 FROM animal_listing l JOIN animal a ON l.animal_id=a.id LEFT JOIN auction u ON u.animal_listing_id=l.id
 JOIN ownership h ON h.animal_id=a.id AND h.ends_at IS NULL AND h.owner_id=l.seller_id
 WHERE l.closed_at IS NULL AND a.ended_on IS NULL AND NOT EXISTS(SELECT FROM animal_flag WHERE animal_id=a.id AND closed_at IS NULL)
 ORDER BY l.created_at DESC),
 'deals',ARRAY(SELECT jsonb_build_object('id',t.id,'animal',t.animal_id,'number',a.passport_no,'price',t.agreed_minor,
 'selling',t.seller_id=o,'seller_ok',t.seller_confirmed IS NOT NULL,'buyer_ok',t.buyer_confirmed IS NOT NULL,
 'completed',t.completed_at,'cancelled',t.cancelled_at)
 FROM transfer t JOIN animal a ON a.id=t.animal_id WHERE o IN(t.seller_id,t.buyer_id) AND t.listing_id IS NOT NULL ORDER BY t.created_at DESC));
END$$;

CREATE FUNCTION passport_detail(k uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF NOT passport_owner(k) THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN (SELECT jsonb_build_object('number',a.passport_no,'species',a.species,'breed',a.breed,'sex',a.sex,
 'born',a.born,'estimated',a.estimated,'markings',a.markings,
 'photo',(SELECT encode(jpeg,'base64') FROM animal_photo WHERE animal_id=k),
 'tags',ARRAY(SELECT jsonb_build_object('type',kind,'issuer',issuer,'value',tag) FROM animal_tag WHERE animal_id=k AND retired_at IS NULL),
 'parents',ARRAY(SELECT jsonb_build_object('relation',p.relation,'number',b.passport_no) FROM parentage p JOIN animal b ON b.id=p.parent_id WHERE p.animal_id=k),
 'history',ARRAY(SELECT jsonb_build_object('start',starts_at,'end',ends_at,'mine',owner_id=current_org())
 FROM ownership WHERE animal_id=k ORDER BY starts_at DESC),
 'flags',ARRAY(SELECT reason FROM animal_flag WHERE animal_id=k AND closed_at IS NULL),
 'events',ARRAY(SELECT jsonb_build_object('kind',kind,'day',event_date,'weight',weight_kg,'notes',details)
 FROM animal_event WHERE animal_id=k ORDER BY event_date DESC,created_at DESC)) FROM animal a WHERE a.id=k);
END$$;

CREATE FUNCTION passport_action(req uuid,hash_in text,b jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); action text:=b->>'action'; k uuid:=(b->>'animal')::uuid;
 d date:=(b->>'day')::date; today date:=(now() AT TIME ZONE 'Africa/Maseru')::date;
 prior passport_request; a animal; parent animal; rel text; l animal_listing; au auction; deal transfer;
 amount bigint:=(b->>'amount')::bigint; winner uuid; high bigint; ret jsonb; result_id uuid;
BEGIN
 IF NOT allowed(ARRAY['owner','manager','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,5));
 SELECT * INTO prior FROM passport_request WHERE org_id=o AND request_id=req;
 IF FOUND THEN
  IF prior.actor_id<>u OR prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF d>today THEN RAISE EXCEPTION 'invalid animal date' USING ERRCODE='22023'; END IF;
 IF action='register' THEN
  IF NOT allowed(ARRAY['owner','manager']) THEN RAISE EXCEPTION 'denied'; END IF;
  INSERT INTO animal(passport_no,species,breed,sex,born,estimated,markings)
  VALUES('IF-LS-'||upper(replace(gen_random_uuid()::text,'-','')),b->>'species',b->>'breed',b->>'sex',d,(b->>'estimated')::boolean,b->>'markings')
  RETURNING * INTO a;
  k:=a.id;
  INSERT INTO ownership(animal_id,owner_id,starts_at,proof_ref) VALUES(k,o,clock_timestamp(),b->>'evidence');
  INSERT INTO animal_tag(animal_id,issuer,tag,kind) VALUES(k,upper(b->>'issuer'),upper(b->>'tag'),b->>'tag_kind');
  -- Parents must already exist. No post-registration rewiring or cycles.
  FOREACH rel IN ARRAY ARRAY['dam','sire'] LOOP
   IF b->>rel IS NOT NULL THEN
    SELECT * INTO parent FROM animal WHERE id=(b->>rel)::uuid FOR UPDATE;
    IF NOT FOUND OR NOT passport_owner(parent.id) THEN RAISE EXCEPTION 'denied'; END IF;
    IF parent.species<>a.species OR parent.sex<>(CASE WHEN rel='dam' THEN 'female' ELSE 'male' END) OR parent.born>=a.born
    THEN RAISE EXCEPTION 'invalid parent' USING ERRCODE='22023'; END IF;
    INSERT INTO parentage(animal_id,parent_id,relation) VALUES(k,parent.id,rel);
   END IF;
  END LOOP;
  result_id:=k;
 ELSE
  SELECT * INTO a FROM animal WHERE id=k AND ended_on IS NULL FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  IF action IN ('weight','breeding','photo','flag','tag','list','withdraw') AND NOT passport_owner(k) THEN RAISE EXCEPTION 'denied'; END IF;
  IF action='list' AND EXISTS(SELECT FROM animal_flag WHERE animal_id=k AND closed_at IS NULL)
  THEN RAISE EXCEPTION 'animal on hold'; END IF;
  IF action IN ('list','bid','buy','close','withdraw','confirm','cancel') AND NOT allowed(ARRAY['owner','buyer']) THEN RAISE EXCEPTION 'denied'; END IF;
  IF action IN ('weight','breeding') THEN
   IF d<a.born THEN RAISE EXCEPTION 'invalid animal date' USING ERRCODE='22023'; END IF;
   INSERT INTO animal_event(animal_id,source_id,kind,event_date,weight_kg,details,author_id)
   VALUES(k,o,action,d,(b->>'weight')::numeric,b->>'notes',u) RETURNING id INTO result_id;
  ELSIF action='photo' THEN
   INSERT INTO animal_photo(animal_id,jpeg,recorded_by) VALUES(k,decode(b->>'jpeg','base64'),u)
   ON CONFLICT(animal_id) DO UPDATE SET jpeg=excluded.jpeg,recorded_by=u,recorded_at=now();
  ELSIF action='tag' THEN
   INSERT INTO animal_tag(animal_id,issuer,tag,kind) VALUES(k,upper(b->>'issuer'),upper(b->>'tag'),b->>'tag_kind') RETURNING id INTO result_id;
  ELSIF action='flag' THEN
   INSERT INTO animal_flag(animal_id,reason,reporter_id) VALUES(k,b->>'reason',u) RETURNING id INTO result_id;
   UPDATE animal_listing SET closed_at=now() WHERE animal_id=k AND closed_at IS NULL;
   UPDATE transfer SET cancelled_at=now() WHERE animal_id=k AND completed_at IS NULL AND cancelled_at IS NULL AND listing_id IS NOT NULL;
  ELSIF action='list' THEN
   IF EXISTS(SELECT FROM transfer WHERE animal_id=k AND listing_id IS NOT NULL AND completed_at IS NULL AND cancelled_at IS NULL)
   THEN RAISE EXCEPTION 'transaction pending'; END IF;
   INSERT INTO animal_listing(animal_id,seller_id,asking_minor,currency) VALUES(k,o,amount,'LSL') RETURNING id INTO result_id;
   IF b->>'closes' IS NOT NULL THEN
    INSERT INTO auction(animal_listing_id,opens_at,closes_at,reserve_minor,step_minor)
    VALUES(result_id,clock_timestamp(),(b->>'closes')::timestamptz,amount,(b->>'step')::bigint);
   END IF;
  ELSIF action IN ('buy','bid','close','withdraw') THEN
   SELECT * INTO l FROM animal_listing WHERE animal_id=k AND id=(b->>'listing')::uuid AND closed_at IS NULL FOR UPDATE;
   IF NOT FOUND OR EXISTS(SELECT FROM animal_flag WHERE animal_id=k AND closed_at IS NULL)
      OR NOT EXISTS(SELECT FROM ownership WHERE animal_id=k AND ends_at IS NULL AND owner_id=l.seller_id)
   THEN RAISE EXCEPTION 'listing closed'; END IF;
   SELECT * INTO au FROM auction WHERE animal_listing_id=l.id;
   IF action IN ('close','withdraw') AND l.seller_id<>o THEN RAISE EXCEPTION 'denied'; END IF;
   IF action IN ('bid','buy') AND (l.seller_id=o OR EXISTS(SELECT FROM membership WHERE org_id=l.seller_id AND account_id=u AND revoked_at IS NULL))
   THEN RAISE EXCEPTION 'denied'; END IF;
   IF action='withdraw' THEN
    IF EXISTS(SELECT FROM bid WHERE auction_id=au.id) THEN RAISE EXCEPTION 'active bids'; END IF;
   ELSIF action='buy' THEN
    IF au.id IS NOT NULL OR amount<>l.asking_minor THEN RAISE EXCEPTION 'price changed'; END IF;
    winner:=o;
   ELSIF action='bid' THEN
    SELECT max(amount_minor) INTO high FROM bid WHERE auction_id=au.id;
    IF au.id IS NULL OR clock_timestamp()>=au.closes_at OR amount<coalesce(high+au.step_minor,l.asking_minor)
    THEN RAISE EXCEPTION 'bid rejected'; END IF;
    INSERT INTO bid(auction_id,bidder_id,amount_minor,request_key) VALUES(au.id,o,amount,req) RETURNING id INTO result_id;
   ELSE
    IF au.id IS NULL OR clock_timestamp()<au.closes_at THEN RAISE EXCEPTION 'auction active'; END IF;
    SELECT bidder_id,amount_minor INTO winner,amount FROM bid WHERE auction_id=au.id AND amount_minor>=au.reserve_minor ORDER BY amount_minor DESC LIMIT 1;
   END IF;
   IF action<>'bid' THEN
    UPDATE animal_listing SET closed_at=clock_timestamp() WHERE id=l.id;
    IF winner IS NOT NULL THEN
     INSERT INTO transfer(animal_id,seller_id,buyer_id,listing_id,agreed_minor)
     VALUES(k,l.seller_id,winner,l.id,amount) RETURNING id INTO result_id;
    END IF;
   END IF;
  ELSIF action IN ('confirm','cancel') THEN
   SELECT * INTO deal FROM transfer WHERE animal_id=k AND id=(b->>'deal')::uuid AND listing_id IS NOT NULL
    AND o IN (seller_id,buyer_id) AND completed_at IS NULL AND cancelled_at IS NULL FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
   IF action='confirm' AND EXISTS(SELECT FROM animal_flag WHERE animal_id=k AND closed_at IS NULL) THEN RAISE EXCEPTION 'animal on hold'; END IF;
   IF action='cancel' THEN UPDATE transfer SET cancelled_at=now() WHERE id=deal.id;
   ELSIF u IN(deal.buyer_actor,deal.seller_actor) THEN RAISE EXCEPTION 'already confirmed';
   ELSIF o=deal.seller_id THEN UPDATE transfer SET seller_confirmed=now(),seller_actor=u WHERE id=deal.id;
   ELSE UPDATE transfer SET buyer_confirmed=now(),buyer_actor=u WHERE id=deal.id;
   END IF;
   result_id:=deal.id;
  ELSE RAISE EXCEPTION 'denied';
  END IF;
 END IF;
 ret:=jsonb_build_object('animal',k,'number',a.passport_no,'id',result_id);
 INSERT INTO passport_request(org_id,actor_id,request_id,fingerprint,result) VALUES(o,u,req,hash_in,ret);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,action,'animal',k);
 RETURN ret;
END$$;

-- Administrative pilot operation. Intentionally not granted to the API login.
CREATE FUNCTION review_passport(tid uuid,reviewer uuid,clearance label,settlement label)
RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE t transfer;
BEGIN
 PERFORM FROM animal WHERE id=(SELECT animal_id FROM transfer WHERE id=tid) FOR UPDATE;
 SELECT * INTO STRICT t FROM transfer WHERE id=tid AND listing_id IS NOT NULL FOR UPDATE;
 IF t.cancelled_at IS NOT NULL OR t.completed_at IS NOT NULL OR t.seller_actor IS NULL OR t.buyer_actor IS NULL
 OR t.seller_actor=t.buyer_actor OR reviewer IN (t.seller_actor,t.buyer_actor)
 OR NOT EXISTS(SELECT FROM account WHERE id=reviewer AND enabled)
 OR EXISTS(SELECT FROM membership WHERE account_id=reviewer AND org_id IN(t.seller_id,t.buyer_id) AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'independent review required'; END IF;
 UPDATE transfer SET reviewer_id=reviewer,clearance_ref=clearance,settlement_ref=settlement WHERE id=tid;
 PERFORM complete_transfer(tid);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(t.seller_id,reviewer,'review','transfer',tid);
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION passport_book(),passport_detail(uuid),passport_action(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
