SET LOCAL search_path=ifarm,public;
CREATE TABLE employment(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), org_id uuid NOT NULL, farm_id uuid NOT NULL,
 staff_no label NOT NULL, name label NOT NULL, job label NOT NULL,
 kind text NOT NULL CHECK(kind IN ('casual','permanent')), starts date NOT NULL, ends date CHECK(ends>=starts),
 basis text NOT NULL CHECK(basis IN ('hourly','monthly')), rate bigint NOT NULL CHECK(rate BETWEEN 1 AND 1000000000),
 overtime_rate bigint NOT NULL CHECK(overtime_rate BETWEEN 1 AND 1000000000), revision integer NOT NULL DEFAULT 0,
 FOREIGN KEY(org_id,farm_id) REFERENCES farm(org_id,id), UNIQUE(org_id,id)
);
CREATE UNIQUE INDEX staff_number ON employment(org_id,lower(staff_no));
CREATE TABLE work_day(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), employee uuid NOT NULL REFERENCES employment, day date NOT NULL,
 regular integer NOT NULL CHECK(regular>=0), overtime integer NOT NULL CHECK(overtime>=0),
 CHECK(regular+overtime<=1440), UNIQUE(employee,day)
);
CREATE TABLE work_task(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), employee uuid NOT NULL REFERENCES employment,
 title label NOT NULL,due date NOT NULL, completed_at timestamptz
);
CREATE INDEX task_due ON work_task(employee,due);
CREATE TABLE wage_slip(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),org_id uuid NOT NULL,employee uuid NOT NULL,
 period_start date NOT NULL CHECK(extract(day FROM period_start)=1),
 regular integer NOT NULL,overtime integer NOT NULL,base_minor bigint NOT NULL,extra_minor bigint NOT NULL,
 issued_at timestamptz NOT NULL DEFAULT now(),cash_id uuid UNIQUE,paid_on date,
 FOREIGN KEY(org_id,employee) REFERENCES employment(org_id,id),
 FOREIGN KEY(org_id,cash_id) REFERENCES cash_entry(org_id,id),
 CHECK(base_minor+extra_minor>0),CHECK((cash_id IS NULL)=(paid_on IS NULL)),UNIQUE(employee,period_start)
);
CREATE TABLE workforce_request(
 org_id uuid REFERENCES organisation,person uuid REFERENCES account,request_id uuid,
 fingerprint text NOT NULL,result uuid NOT NULL,PRIMARY KEY(org_id,person,request_id)
);
-- Round once per pay component. Contract dates include both endpoints.
CREATE FUNCTION wage_preview(e employment,m date) RETURNS TABLE(regular int,overtime int,base_minor bigint,extra_minor bigint)
LANGUAGE sql STABLE SET search_path=pg_catalog,ifarm,pg_temp AS $$
 WITH bounds AS (SELECT (m+interval '1 month')::date stop_day),
 hours AS (SELECT coalesce(sum(w.regular),0)::int r,coalesce(sum(w.overtime),0)::int ot
 FROM work_day w,bounds WHERE w.employee=e.id AND w.day>=m AND w.day<stop_day)
 SELECT r,ot,round(CASE WHEN e.basis='hourly' THEN e.rate::numeric*r/60
 ELSE e.rate::numeric*(least(stop_day-1,e.ends)-greatest(m,e.starts)+1)/(stop_day-m) END)::bigint,
 round(e.overtime_rate::numeric*ot/60)::bigint FROM hours,bounds
$$;

CREATE FUNCTION workforce_book(period_start date) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); own boolean:=allowed(ARRAY['owner']); today date:=(now() AT TIME ZONE 'Africa/Maseru')::date;
 m date:=coalesce(period_start,date_trunc('month',today)::date); stop_day date:=(m+interval '1 month')::date;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;
 IF extract(day FROM m)<>1 THEN RAISE EXCEPTION 'invalid period'; END IF;
 RETURN jsonb_build_object('today',today,'month',m,'last',stop_day-1,'owner',own,
 'farms',ARRAY(SELECT jsonb_build_object('id',id,'name',name) FROM farm WHERE org_id=o ORDER BY name),
 'staff',ARRAY(SELECT jsonb_build_object('id',e.id,'farm',e.farm_id,'number',e.staff_no,'name',e.name,'job',e.job,
 'kind',e.kind,'start',e.starts,'end',e.ends,'revision',e.revision,'locked',s.id IS NOT NULL,
 'regular',v.regular,'overtime',v.overtime,
 'days',ARRAY(SELECT jsonb_build_object('day',w.day,'regular',w.regular,'overtime',w.overtime)
 FROM work_day w WHERE w.employee=e.id AND w.day>=m AND w.day<stop_day ORDER BY w.day),
 'tasks',ARRAY(SELECT jsonb_build_object('id',t.id,'due',t.due,'title',t.title,'done',t.completed_at IS NOT NULL)
 FROM work_task t WHERE t.employee=e.id AND t.due>=m AND t.due<stop_day ORDER BY t.due,t.title),
 'pay',CASE WHEN own THEN jsonb_build_object('basis',e.basis,'rate',e.rate,'overtimeRate',e.overtime_rate,
 'base',coalesce(s.base_minor,v.base_minor),'extra',coalesce(s.extra_minor,v.extra_minor),
 'slip',s.id,'issued',s.issued_at,'paid',s.paid_on) END)
 FROM employment e CROSS JOIN LATERAL wage_preview(e,m) v
 LEFT JOIN wage_slip s ON s.employee=e.id AND s.period_start=m
 WHERE e.org_id=o AND e.starts<stop_day AND (e.ends IS NULL OR e.ends>=m) ORDER BY e.name,e.staff_no));
END$$;

CREATE FUNCTION workforce_save(req uuid,fingerprint_in text,b jsonb) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org();u uuid:=actor();own boolean:=allowed(ARRAY['owner']);op text:=b->>'action';
 today date:=(now() AT TIME ZONE 'Africa/Maseru')::date; prior workforce_request; e employment; k uuid;
 d date:=(b->>'day')::date; m date:=date_trunc('month',d)::date; s wage_slip; cash uuid; v record;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 OR (NOT own AND op NOT IN ('attendance','assign','complete')) THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,17));
 SELECT * INTO prior FROM workforce_request WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>fingerprint_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op='register' THEN
  INSERT INTO employment(org_id,farm_id,staff_no,name,job,kind,starts,ends,basis,rate,overtime_rate)
  SELECT o,id,b->>'number',b->>'name',b->>'job',b->>'kind',d,(b->>'end')::date,b->>'basis',
  (b->>'rate')::bigint,(b->>'overtime_rate')::bigint FROM farm WHERE id=(b->>'farm')::uuid AND org_id=o RETURNING id INTO k;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 ELSE
  -- Serialize edits, issue and payment per employee. Recheck state after taking the lock.
  SELECT * INTO e FROM employment WHERE id=(b->>'employee')::uuid AND org_id=o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  IF op IN ('attendance','assign') AND (d<e.starts OR d>e.ends) THEN RAISE EXCEPTION 'contract dates'; END IF;
  IF op IN ('attendance','issue') THEN
   IF e.revision IS DISTINCT FROM (b->>'revision')::integer OR EXISTS(
    SELECT FROM wage_slip WHERE employee=e.id AND period_start=m) THEN RAISE EXCEPTION 'locked period'; END IF;
  END IF;
  IF op='attendance' THEN
   IF d>today THEN RAISE EXCEPTION 'future attendance'; END IF;
   INSERT INTO work_day(employee,day,regular,overtime) VALUES(e.id,d,(b->>'regular')::int,(b->>'overtime')::int)
   ON CONFLICT(employee,day) DO UPDATE SET regular=excluded.regular,overtime=excluded.overtime RETURNING id INTO k;
   UPDATE employment SET revision=revision+1 WHERE id=e.id;
  ELSIF op='assign' THEN
   INSERT INTO work_task(employee,title,due) VALUES(e.id,b->>'title',d) RETURNING id INTO k;
  ELSIF op='complete' THEN
   UPDATE work_task SET completed_at=now() WHERE employee=e.id AND id=(b->>'task')::uuid AND completed_at IS NULL RETURNING id INTO k;
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  ELSIF op='issue' THEN
   IF b->'confirmed' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'denied'; END IF;
   IF d<>m OR m+interval '1 month'>today OR e.starts>=m+interval '1 month' OR e.ends<m
   THEN RAISE EXCEPTION 'invalid period'; END IF;
   SELECT * INTO v FROM wage_preview(e,m);
   IF v.base_minor+v.extra_minor<=0 OR v.base_minor+v.extra_minor IS DISTINCT FROM (b->>'gross')::bigint
   THEN RAISE EXCEPTION 'locked period'; END IF;
   INSERT INTO wage_slip(org_id,employee,period_start,regular,overtime,base_minor,extra_minor)
   VALUES(o,e.id,m,v.regular,v.overtime,v.base_minor,v.extra_minor) RETURNING id INTO k;
  ELSIF op='paid' THEN
   SELECT * INTO s FROM wage_slip WHERE employee=e.id AND id=(b->>'slip')::uuid FOR UPDATE;
   IF NOT FOUND OR b->'confirmed' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'denied'; END IF;
   IF s.cash_id IS NOT NULL THEN RAISE EXCEPTION 'already posted'; END IF;
   IF d>today OR d<(s.issued_at AT TIME ZONE 'Africa/Maseru')::date THEN RAISE EXCEPTION 'payment date'; END IF;
   INSERT INTO cash_entry(org_id,farm_id,category,day,signed_minor,currency,source_key)
   VALUES(o,e.farm_id,'Wages',d,-(s.base_minor+s.extra_minor),'LSL',s.id) RETURNING id INTO cash;
   UPDATE wage_slip SET cash_id=cash,paid_on=d WHERE id=s.id RETURNING id INTO k;
  ELSE RAISE EXCEPTION 'denied';
  END IF;
 END IF;
 INSERT INTO workforce_request VALUES(o,u,req,fingerprint_in,k);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,'workforce',k);
 RETURN k;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION workforce_book(date),workforce_save(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
