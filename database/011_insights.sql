SET LOCAL search_path=ifarm,public;

-- A dedicated simulated recipient with no interactive credentials.
WITH recipient AS (
 INSERT INTO organisation(name,kind) VALUES('iFarm Research Information Tank','research') RETURNING id
), lead_person AS (
 INSERT INTO account(issuer,subject,enabled) VALUES('ifarm-pilot','rit-v1',false) RETURNING id
)
INSERT INTO study(org_id,title,protocol,lead_id,review_date)
 SELECT recipient.id,'District production pilot','rit-weekly-v1',lead_person.id,current_date+365 FROM recipient,lead_person;

CREATE VIEW rit_study AS SELECT s.* FROM study s JOIN account a ON a.id=s.lead_id
 WHERE s.protocol='rit-weekly-v1' AND a.issuer='ifarm-pilot' AND a.subject='rit-v1';
CREATE VIEW rit_participants AS
 SELECT c.id,c.org_id,c.expires_at FROM consent c JOIN enrolment e ON e.consent_id=c.id
 JOIN rit_study s ON s.id=e.study_id JOIN organisation o ON o.id=c.org_id
 JOIN membership m ON m.org_id=c.org_id AND m.account_id=c.account_id AND m.role_code='owner'
 JOIN account a ON a.id=m.account_id
 WHERE c.purpose='research:'||s.id::text AND c.recipient_id=s.org_id AND c.policy_version=s.protocol
 AND c.revoked_at IS NULL AND c.expires_at>statement_timestamp() AND o.active AND a.enabled
 AND m.revoked_at IS NULL AND s.review_date>=(now() AT TIME ZONE 'Africa/Maseru')::date;

CREATE TABLE rit_preference (
 org_id uuid PRIMARY KEY REFERENCES organisation, revision integer NOT NULL DEFAULT 0,
 consent_id uuid UNIQUE REFERENCES consent
);
CREATE FUNCTION rit_choice(opt_in boolean, expected integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); pref rit_preference; s study; k uuid;
BEGIN
 IF NOT allowed(ARRAY['owner']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 INSERT INTO rit_preference(org_id) VALUES(o) ON CONFLICT DO NOTHING;
 SELECT * INTO STRICT pref FROM rit_preference WHERE org_id=o FOR UPDATE;
 IF expected IS DISTINCT FROM pref.revision THEN RAISE EXCEPTION 'stale preference'; END IF;
 SELECT * INTO STRICT s FROM rit_study;
 UPDATE consent SET revoked_at=now() WHERE id=pref.consent_id AND revoked_at IS NULL;
 IF opt_in THEN
  IF s.review_date<(now() AT TIME ZONE 'Africa/Maseru')::date THEN RAISE EXCEPTION 'study ended'; END IF;
  INSERT INTO consent(org_id,account_id,recipient_id,purpose,policy_version,expires_at)
  VALUES(o,u,s.org_id,'research:'||s.id::text,s.protocol,
  least(now()+interval '90 days',(s.review_date+1)::timestamp AT TIME ZONE 'Africa/Maseru')) RETURNING id INTO k;
  INSERT INTO enrolment(study_id,consent_id,participant_code) VALUES(s.id,k,gen_random_uuid()::text);
 END IF;
 UPDATE rit_preference SET revision=revision+1,consent_id=k WHERE org_id=o;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id)
 VALUES(o,u,CASE WHEN opt_in THEN 'join' ELSE 'withdraw' END,'study',s.id);
 RETURN pref.revision+1;
END$$;

-- One frozen cell per district, product and completed Monday-Sunday week.
-- Never recalculate a published cell with a changed contributor set.
CREATE TABLE rit_week (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), district_id uuid NOT NULL REFERENCES district,
 product_id uuid NOT NULL REFERENCES product, week_start date NOT NULL,
 usable numeric NOT NULL CHECK(usable>0), consent_ids uuid[] NOT NULL CHECK(cardinality(consent_ids)>=5),
 method label NOT NULL DEFAULT 'rit-weekly-v1', captured_at timestamptz NOT NULL DEFAULT now(),
 reviewer uuid REFERENCES account, released_at timestamptz, retired_at timestamptz,
 UNIQUE(district_id,product_id,week_start)
);
CREATE FUNCTION rit_capture() RETURNS integer LANGUAGE plpgsql
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE monday date:=date_trunc('week',now() AT TIME ZONE 'Africa/Maseru')::date; n integer;
BEGIN
 WITH totals AS (
  SELECT f.district_id,r.product_id,c.id AS permission,sum(r.usable) AS amount
  FROM production_run r JOIN site t ON t.id=r.site_id JOIN farm f ON f.id=t.farm_id
  JOIN rit_preference pref ON pref.org_id=r.org_id JOIN rit_participants c ON c.id=pref.consent_id AND c.org_id=r.org_id
  WHERE r.day>=monday-7 AND r.day<monday
  GROUP BY f.district_id,r.product_id,c.id HAVING sum(r.usable)>0
 )
 INSERT INTO rit_week(district_id,product_id,week_start,usable,consent_ids)
 SELECT district_id,product_id,monday-7,sum(amount),array_agg(permission ORDER BY permission)
 FROM totals GROUP BY district_id,product_id HAVING count(*)>=5 AND max(amount)<=sum(amount)*0.4
 ON CONFLICT DO NOTHING;
 GET DIAGNOSTICS n=ROW_COUNT;
 RETURN n;
END$$;
CREATE VIEW rit_valid AS SELECT w.* FROM rit_week w WHERE w.retired_at IS NULL
 AND w.week_start+35>(now() AT TIME ZONE 'Africa/Maseru')::date
 AND NOT EXISTS(SELECT FROM unnest(w.consent_ids) AS ids(k)
 WHERE NOT EXISTS(SELECT FROM rit_participants c WHERE c.id=ids.k));

-- Privileged operator only. Reviewer must be independent of participants.
CREATE FUNCTION rit_release(k uuid,person uuid) RETURNS void LANGUAGE plpgsql
SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 UPDATE rit_week w SET reviewer=person,released_at=clock_timestamp()
 WHERE w.id=k AND w.released_at IS NULL AND EXISTS(SELECT FROM rit_valid v WHERE v.id=k)
 AND EXISTS(SELECT FROM account WHERE id=person AND enabled)
 AND NOT EXISTS(SELECT FROM membership m JOIN consent c ON c.org_id=m.org_id
 WHERE c.id=ANY(w.consent_ids) AND m.account_id=person AND m.revoked_at IS NULL);
 IF NOT FOUND THEN RAISE EXCEPTION 'review rejected'; END IF;
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id)
 SELECT org_id,person,'release','rit_week',k FROM rit_study;
END$$;

CREATE FUNCTION rit_dashboard() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); today date:=(now() AT TIME ZONE 'Africa/Maseru')::date;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
 'today',today,'can_edit',allowed(ARRAY['owner']),
 'revision',coalesce((SELECT revision FROM rit_preference WHERE org_id=o),0),
 'until',(SELECT expires_at FROM rit_participants WHERE org_id=o),
 'weeks',ARRAY(
 SELECT jsonb_build_object('product',p.name,'unit',p.base_unit,'start',today-7*(1+((today-1-r.day)/7)),
 'days',count(DISTINCT r.day),'gross',sum(r.gross),'rejected',sum(r.rejected),'usable',sum(r.usable))
 FROM production_run r JOIN product p ON p.id=r.product_id WHERE r.org_id=o AND r.day BETWEEN today-28 AND today-1
 GROUP BY p.name,p.base_unit,((today-1-r.day)/7) ORDER BY p.name,((today-1-r.day)/7)),
 'outlook',ARRAY(
 SELECT jsonb_build_object('group',g.name,'site',t.name,'product',p.name,'unit',p.base_unit,'days',count(r.id),
 'estimate',CASE WHEN count(r.id)=7 AND (array_agg(r.closing_count ORDER BY r.day DESC))[1]>0
 THEN sum(r.usable) END)
 FROM flock g JOIN site t ON t.id=g.site_id JOIN product p ON p.code=CASE g.species WHEN 'chicken' THEN 'EGG' WHEN 'cattle' THEN 'MILK' END
 LEFT JOIN production_run r ON r.flock_id=g.id AND r.day BETWEEN today-7 AND today-1
 WHERE g.org_id=o AND g.opening_count IS NOT NULL GROUP BY g.id,t.name,p.name,p.base_unit ORDER BY g.name),
 'crops',ARRAY(
 SELECT jsonb_build_object('field',f.name,'product',p.name,'unit',p.base_unit,'amount',x.amount,
 'start',x.available_from,'end',x.available_to)
 FROM season s JOIN field f ON f.id=s.field_id JOIN product p ON p.id=s.product_id
 JOIN LATERAL (SELECT * FROM forecast WHERE season_id=s.id ORDER BY created_at DESC,id LIMIT 1) x ON true
 WHERE s.org_id=o AND s.finished IS NULL AND x.available_to>=today
 AND NOT EXISTS(SELECT FROM production_run r WHERE r.season_id=s.id) ORDER BY x.available_from),
 'districts',ARRAY(
 SELECT jsonb_build_object('district',d.name,'product',p.name,'unit',p.base_unit,'start',v.week_start,
 'usable',v.usable,'contributors',cardinality(v.consent_ids),'method',v.method)
 FROM rit_valid v JOIN district d ON d.id=v.district_id JOIN product p ON p.id=v.product_id
 WHERE v.released_at IS NOT NULL ORDER BY v.week_start DESC,d.name,p.name));
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION rit_dashboard(),rit_choice(boolean,integer) TO ifarm_runtime;
SET LOCAL search_path=public;
