SET LOCAL search_path=ifarm,public;
-- No direct runtime grants on credentials or invitations.
CREATE TABLE login_profile (
 person uuid PRIMARY KEY REFERENCES account(id),
 email text NOT NULL UNIQUE CHECK(email=lower(email)),
 display_name label NOT NULL,
 password_hash label NOT NULL,
 recovery_digest bytea NOT NULL UNIQUE,
 home uuid NOT NULL REFERENCES organisation(id),
 changed_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX pass_person ON access_pass(actor_id,org_id) WHERE revoked_at IS NULL;
CREATE TABLE auth_limit (
 bucket bytea PRIMARY KEY,
 resets timestamptz NOT NULL,
 tries int NOT NULL
);
CREATE TABLE team_invite (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL REFERENCES organisation(id),
 recipient uuid NOT NULL REFERENCES login_profile(person),
 issued_by uuid NOT NULL REFERENCES login_profile(person),
 token_hash bytea UNIQUE NOT NULL,
 role_code text NOT NULL CHECK(role_code IN ('manager','worker')),
 site_id uuid,
 expires_at timestamptz NOT NULL DEFAULT now()+interval '24 hours',
 closed_at timestamptz,
 CHECK((role_code='worker')=(site_id IS NOT NULL)),
 CHECK(recipient<>issued_by),
 FOREIGN KEY(org_id,site_id) REFERENCES site(org_id,id)
);
CREATE INDEX team_pending ON team_invite(org_id,recipient) WHERE closed_at IS NULL;

CREATE FUNCTION count_attempt(k bytea, maximum int) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE attempts int;
BEGIN
 INSERT INTO auth_limit VALUES(k,now()+interval '10 minutes',1)
 ON CONFLICT(bucket) DO UPDATE SET
 tries=CASE WHEN auth_limit.resets<=now() THEN 1 ELSE auth_limit.tries+1 END,
 resets=CASE WHEN auth_limit.resets<=now() THEN excluded.resets ELSE auth_limit.resets END
 RETURNING tries INTO attempts;
 RETURN attempts<=maximum;
END$$;
CREATE FUNCTION enroll(mail text,full_name text,kind_in text,workspace_name text,ph text,recovery bytea,token bytea)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE u uuid:=gen_random_uuid(); o uuid; r text;
BEGIN
 IF kind_in NOT IN ('farmer','buyer') THEN RAISE EXCEPTION 'denied'; END IF;
 r:=CASE kind_in WHEN 'farmer' THEN 'owner' ELSE 'buyer' END;
 INSERT INTO account(id,issuer,subject,locale) VALUES(u,'ifarm-local',u::text,'en');
 INSERT INTO organisation(name,kind) VALUES(workspace_name,kind_in) RETURNING id INTO o;
 INSERT INTO membership(org_id,account_id,role_code) VALUES(o,u,r);
 INSERT INTO login_profile(person,email,display_name,password_hash,recovery_digest,home)
 VALUES(u,mail,full_name,ph,recovery,o);
 INSERT INTO access_pass VALUES(token,u,o,r,now()+interval '8 hours',NULL);
END$$;
CREATE FUNCTION login_hash(mail text) RETURNS text LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT password_hash::text FROM login_profile JOIN account ON id=person WHERE email=mail AND enabled
$$;
-- Recheck the password version under a row lock to fence concurrent resets.
CREATE FUNCTION issue_pass(mail text,expected text,token bytea) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE p login_profile;
BEGIN
 SELECT * INTO p FROM login_profile WHERE email=mail AND password_hash=expected FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 INSERT INTO access_pass
 SELECT token,p.person,p.home,m.role_code,now()+interval '8 hours',NULL
 FROM membership m JOIN organisation o ON o.id=m.org_id
 WHERE m.account_id=p.person AND m.org_id=p.home AND m.revoked_at IS NULL AND o.active LIMIT 1;
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
END$$;
CREATE FUNCTION reset_secret(mail text,proof bytea,new_hash text,new_recovery bytea)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE u uuid;
BEGIN
 UPDATE login_profile SET password_hash=new_hash,recovery_digest=new_recovery,changed_at=now()
 WHERE email=mail AND recovery_digest=proof RETURNING person INTO u;
 IF NOT FOUND THEN RETURN false; END IF;
 UPDATE access_pass SET revoked_at=now() WHERE actor_id=u AND revoked_at IS NULL;
 RETURN true;
END$$;
CREATE FUNCTION change_secret(expected text,new_hash text,new_recovery bytea)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 UPDATE login_profile SET password_hash=new_hash,recovery_digest=new_recovery,changed_at=now()
 WHERE person=actor() AND password_hash=expected;
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 UPDATE access_pass SET revoked_at=now() WHERE actor_id=actor() AND revoked_at IS NULL;
END$$;
CREATE FUNCTION sign_out(token bytea,everywhere boolean) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 UPDATE access_pass SET revoked_at=now() WHERE actor_id=actor() AND (everywhere OR digest=token) AND revoked_at IS NULL
$$;
CREATE FUNCTION switch_workspace(token bytea,target uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE r text;
BEGIN
 SELECT m.role_code INTO r FROM membership m JOIN organisation o ON o.id=m.org_id
 WHERE account_id=actor() AND org_id=target AND m.revoked_at IS NULL AND o.active FOR UPDATE OF m;
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 UPDATE access_pass SET org_id=target,role_code=r WHERE actor_id=actor() AND digest=token AND revoked_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
END$$;
CREATE FUNCTION edit_profile(new_name text,language_code text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF language_code NOT IN ('st','en') THEN RAISE EXCEPTION 'denied'; END IF;
 UPDATE login_profile SET display_name=new_name WHERE person=actor();
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 UPDATE account SET locale=language_code WHERE id=actor();
END$$;
CREATE FUNCTION my_profile() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT jsonb_build_object('id',p.person,'email',p.email,'name',p.display_name,'locale',u.locale,
 'current',current_org(),'role',m.role_code,
 'workspaces',ARRAY(SELECT jsonb_build_object('id',o.id,'name',o.name,'role',a.role_code)
 FROM organisation o JOIN membership a ON a.org_id=o.id WHERE a.account_id=p.person AND a.revoked_at IS NULL AND o.active ORDER BY o.name),
 'team',CASE WHEN m.role_code='owner' THEN ARRAY(
 SELECT jsonb_build_object('id',a.id,'name',q.display_name,'role',a.role_code,'site',s.name)
 FROM membership a JOIN login_profile q ON q.person=a.account_id
 LEFT JOIN site_assignment x ON x.membership_id=a.id AND x.ends_at IS NULL LEFT JOIN site s ON s.id=x.site_id
 WHERE a.org_id=current_org() AND a.revoked_at IS NULL AND a.account_id<>actor()) END,
 'pending',CASE WHEN m.role_code='owner' THEN ARRAY(
 SELECT jsonb_build_object('id',i.id,'name',q.display_name,'role',i.role_code,'expires',i.expires_at)
 FROM team_invite i JOIN login_profile q ON q.person=i.recipient WHERE i.org_id=current_org() AND i.closed_at IS NULL AND i.expires_at>now()) END)
 FROM login_profile p JOIN account u ON u.id=p.person JOIN membership m ON m.account_id=p.person
 WHERE p.person=actor() AND m.org_id=current_org() AND m.revoked_at IS NULL
$$;
CREATE FUNCTION invite_staff(target uuid,r text,s uuid,code bytea) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE k uuid;
BEGIN
 IF NOT allowed(ARRAY['owner']) OR target=actor() OR r NOT IN ('manager','worker') THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM FROM organisation WHERE id=current_org() FOR UPDATE;
 IF EXISTS(SELECT FROM membership WHERE org_id=current_org() AND account_id=target AND revoked_at IS NULL) THEN RAISE EXCEPTION 'already assigned'; END IF;
 UPDATE team_invite SET closed_at=now() WHERE org_id=current_org() AND recipient=target AND closed_at IS NULL;
 INSERT INTO team_invite(org_id,recipient,issued_by,token_hash,role_code,site_id)
 VALUES(current_org(),target,actor(),code,r,s) RETURNING id INTO k;
 RETURN k;
END$$;
CREATE TRIGGER log_invite AFTER INSERT OR UPDATE ON team_invite FOR EACH ROW EXECUTE FUNCTION record_change();
CREATE FUNCTION accept_staff(code bytea) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE i team_invite; k uuid;
BEGIN
 SELECT * INTO i FROM team_invite WHERE token_hash=code AND recipient=actor() AND closed_at IS NULL AND expires_at>now() FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT FROM membership WHERE org_id=i.org_id AND account_id=i.issued_by AND role_code='owner' AND revoked_at IS NULL)
 OR EXISTS(SELECT FROM membership WHERE org_id=i.org_id AND account_id=actor() AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'denied'; END IF;
 INSERT INTO membership(org_id,account_id,role_code) VALUES(i.org_id,actor(),i.role_code)
 ON CONFLICT(org_id,account_id,role_code) DO UPDATE SET revoked_at=NULL RETURNING id INTO k;
 IF i.site_id IS NOT NULL THEN
 INSERT INTO site_assignment(org_id,site_id,membership_id) VALUES(i.org_id,i.site_id,k)
 ON CONFLICT(org_id,site_id,membership_id) DO UPDATE SET ends_at=NULL;
 END IF;
 UPDATE team_invite SET closed_at=now() WHERE id=i.id;
 RETURN i.org_id;
END$$;
CREATE FUNCTION remove_staff(k uuid,pending boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE u uuid;
BEGIN
 IF NOT allowed(ARRAY['owner']) THEN RAISE EXCEPTION 'denied'; END IF;
 IF pending THEN
 UPDATE team_invite SET closed_at=now() WHERE id=k AND org_id=current_org() AND closed_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN;
 END IF;
 UPDATE membership SET revoked_at=now() WHERE id=k AND org_id=current_org() AND revoked_at IS NULL
 AND role_code IN ('manager','worker') AND account_id<>actor() RETURNING account_id INTO u;
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 UPDATE site_assignment SET ends_at=now() WHERE membership_id=k AND ends_at IS NULL;
 UPDATE access_pass SET revoked_at=now() WHERE actor_id=u AND org_id=current_org() AND revoked_at IS NULL;
END$$;
CREATE FUNCTION assigned_lots() RETURNS SETOF lot LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT l.* FROM lot l JOIN site_assignment x ON x.site_id=l.site_id
 JOIN membership m ON m.id=x.membership_id WHERE m.org_id=current_org() AND m.account_id=actor()
 AND m.role_code='worker' AND m.revoked_at IS NULL AND (x.ends_at IS NULL OR x.ends_at>now()) AND allowed(ARRAY['worker'])
$$;
CREATE FUNCTION worker_stock() RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.id,'batch',l.code,'product',p.code,'unit',p.base_unit,
 'site',s.name,'free',free_units(l.id),'reserved',reserved(l.id))),'[]'::jsonb)
 FROM assigned_lots() l JOIN site s ON s.id=l.site_id JOIN product p ON p.id=l.product_id
$$;
CREATE OR REPLACE FUNCTION post_stock(k uuid,req uuid,why text,amount numeric,at_time timestamptz) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE prev stock_event;
BEGIN
 IF NOT (allowed(ARRAY['owner','manager']) OR (why='production' AND EXISTS(SELECT FROM assigned_lots() WHERE id=k))) OR why NOT IN ('opening','production','loss','direct_sale','use') THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,1));
 SELECT * INTO prev FROM stock_event WHERE event_key=req AND org_id=current_org();
 IF FOUND THEN
 IF (prev.lot_id,prev.kind,prev.delta,prev.occurred_at,prev.actor_id) IS DISTINCT FROM (k,why,amount,at_time,actor()) THEN RAISE EXCEPTION 'key conflict'; END IF;
 RETURN prev.id; END IF;
 INSERT INTO stock_event(org_id,lot_id,event_key,actor_id,kind,delta,occurred_at) VALUES(current_org(),k,req,actor(),why,amount,at_time) RETURNING id INTO prev.id;
 RETURN prev.id;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION count_attempt(bytea,int),enroll(text,text,text,text,text,bytea,bytea),login_hash(text),
 issue_pass(text,text,bytea),reset_secret(text,bytea,text,bytea),change_secret(text,text,bytea),sign_out(bytea,boolean),
 switch_workspace(bytea,uuid),edit_profile(text,text),my_profile(),invite_staff(uuid,text,uuid,bytea),
 accept_staff(bytea),remove_staff(uuid,boolean),worker_stock() TO ifarm_runtime;
SET LOCAL search_path=public;
