SET LOCAL search_path=ifarm,public;
CREATE TABLE lesson(
 code text PRIMARY KEY, content jsonb NOT NULL, correct int NOT NULL CHECK(correct BETWEEN 0 AND 2)
);
INSERT INTO lesson VALUES
('eggs','{
 "en":{"title":"Counting egg trays","body":"Start with the eggs collected today. Subtract rejects and keep loose eggs separate when listing full trays. For example, 93 collected minus 3 rejected leaves 90 eggs.","quiz":"How many full trays of 30 can you list from 90 eggs?","options":["2","3","4"]},
 "st":{"title":"Ho bala literei tsa mahe","body":"Bala mahe a bokeletsoeng kajeno. Tlosa a senyehileng. Beha a sa tlatseng terei ka thōko. Ha u bokelletse mahe a 93, a 3 a senyehile, ho sala a 90.","quiz":"Mahe a 90 a tlatsa literei tse kae tsa mahe a 30?","options":["2","3","4"]}}',1),
('maize','{
 "en":{"title":"From maize forecast to stock","body":"Record the expected harvest in Crops. After harvest, weigh the maize and set aside what you will keep. Use only the remainder for sale.","quiz":"You expected 500 kg, harvested 420 kg and kept 20 kg. How much can you sell?","options":["500 kg","420 kg","400 kg"]},
 "st":{"title":"Poone e rekisoang","body":"Ngola khakanyo ea kotulo karolong ea Crops. Ka mor’a kotulo, bekha poone ’me u behelle ka thōko eo u tla e boloka. Rekisa e setseng feela.","quiz":"U lebelletse 500 kg, ua kotula 420 kg ’me ua boloka 20 kg. U ka rekisa bokae?","options":["500 kg","420 kg","400 kg"]}}',2),
('weather','{
 "en":{"title":"Reading a rain forecast","body":"In Weather, check the site and date before planning harvest. A forecast of 0 mm means no rain is predicted. A missing day gives no prediction.","quiz":"What does a missing day mean?","options":["Unknown","No rain","Heavy rain"]},
 "st":{"title":"Ho bala ponelopele ea pula","body":"Karolong ea Weather, hlahloba sebaka le letsatsi pele u rera kotulo. 0 mm e bolela hore pula ha ea lebelloa. Letsatsi le sieo ha le na ponelopele.","quiz":"Ho bolela eng ha letsatsi le le sieo?","options":["Ha re tsebe","Pula ha e eo","Pula e matla"]}}',0);
CREATE TABLE lesson_progress(
 org_id uuid REFERENCES organisation,person uuid REFERENCES login_profile,lesson text REFERENCES lesson,
 saved boolean NOT NULL DEFAULT false,complete boolean NOT NULL DEFAULT false,PRIMARY KEY(org_id,person,lesson)
);
ALTER TABLE soil_provider ADD COLUMN extension_enabled boolean NOT NULL DEFAULT false;
CREATE VIEW extension_directory AS SELECT d.* FROM soil_directory d JOIN soil_provider p USING(id)
 WHERE d.role='adviser' AND p.extension_enabled;
CREATE TABLE extension_question(
 id uuid PRIMARY KEY,consent_id uuid UNIQUE NOT NULL REFERENCES consent,adviser uuid NOT NULL REFERENCES soil_provider,
 lesson text NOT NULL REFERENCES lesson,language text NOT NULL CHECK(language IN ('en','st')),
 message text NOT NULL CHECK(length(trim(message)) BETWEEN 1 AND 500),
 answer text CHECK(length(trim(answer)) BETWEEN 1 AND 500)
);
CREATE INDEX ON extension_question(adviser) WHERE answer IS NULL;
CREATE VIEW extension_inbox AS
 SELECT q.*,d.person,d.org_id,c.expires_at FROM extension_question q JOIN consent c ON c.id=q.consent_id
 JOIN extension_directory d ON d.id=q.adviser AND d.org_id=c.recipient_id
 JOIN organisation o ON o.id=c.org_id JOIN account a ON a.id=c.account_id
 WHERE o.active AND a.enabled AND c.revoked_at IS NULL AND c.expires_at>clock_timestamp()
 AND c.purpose='learning:'||q.id AND c.policy_version='pilot-v1' AND q.answer IS NULL
 AND EXISTS(SELECT FROM membership m WHERE m.org_id=c.org_id AND m.account_id=c.account_id AND m.revoked_at IS NULL
 AND m.role_code IN ('owner','worker','manager','buyer'));
CREATE TABLE learning_command(
 org_id uuid REFERENCES organisation,person uuid REFERENCES login_profile,request_id uuid,fingerprint text NOT NULL,
 result jsonb NOT NULL,PRIMARY KEY(org_id,person,request_id)
);
CREATE FUNCTION learning_book() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor();
BEGIN
 IF NOT allowed(ARRAY['owner','worker','manager','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object(
 'lessons',ARRAY(SELECT jsonb_build_object('code',l.code,'content',l.content,'saved',coalesce(p.saved,false),'complete',coalesce(p.complete,false))
 FROM lesson l LEFT JOIN lesson_progress p ON p.lesson=l.code AND p.org_id=o AND p.person=u ORDER BY l.code),
 'advisers',ARRAY(SELECT jsonb_build_object('id',id,'name',title) FROM extension_directory WHERE org_id<>o AND person<>u ORDER BY title),
 'mine',ARRAY(SELECT jsonb_build_object('id',q.id,'lesson',q.lesson,'message',q.message,'name',p.title,'answer',q.answer,'until',c.expires_at,
 'state',CASE WHEN q.answer IS NOT NULL THEN 'Answered' WHEN c.revoked_at IS NOT NULL THEN 'Withdrawn'
 WHEN c.expires_at<=now() THEN 'Expired' WHEN d.id IS NULL THEN 'Unavailable' ELSE 'Pending' END)
 FROM extension_question q JOIN consent c ON c.id=q.consent_id JOIN soil_provider p ON p.id=q.adviser
 LEFT JOIN extension_directory d ON d.id=q.adviser WHERE c.org_id=o AND c.account_id=u ORDER BY c.created_at DESC),
 'inbox',ARRAY(SELECT jsonb_build_object('id',id,'lesson',lesson,'message',message,'language',language,'until',expires_at)
 FROM extension_inbox WHERE org_id=o AND person=u ORDER BY expires_at));
END$$;
CREATE FUNCTION learning_action(req uuid,hash_in text,b jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor(); op text:=b->>'action'; prior learning_command;
 k uuid:=req; topic text:=b->>'lesson'; d extension_directory; c uuid; q extension_question;
 correct_answer boolean; response jsonb:='true';
BEGIN
 IF NOT allowed(ARRAY['owner','worker','manager','buyer']) OR NOT EXISTS(SELECT FROM login_profile WHERE person=u)
 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,14));
 SELECT * INTO prior FROM learning_command WHERE org_id=o AND person=u AND request_id=req;
 IF FOUND THEN
  IF prior.fingerprint<>hash_in THEN RAISE EXCEPTION 'key conflict'; END IF;
  RETURN prior.result;
 END IF;
 IF op IN ('bookmark','quiz','ask') AND NOT EXISTS(SELECT FROM lesson WHERE code=topic) THEN RAISE EXCEPTION 'denied'; END IF;
 IF op='bookmark' THEN
  INSERT INTO lesson_progress(org_id,person,lesson,saved) VALUES(o,u,topic,(b->>'saved')::boolean)
  ON CONFLICT(org_id,person,lesson) DO UPDATE SET saved=excluded.saved;
 ELSIF op='quiz' THEN
  SELECT correct=(b->>'choice')::int INTO correct_answer FROM lesson WHERE code=topic;
  IF correct_answer THEN
   INSERT INTO lesson_progress(org_id,person,lesson,complete) VALUES(o,u,topic,true)
   ON CONFLICT(org_id,person,lesson) DO UPDATE SET complete=true;
  END IF;
  response:=to_jsonb(correct_answer);
 ELSIF op='ask' THEN
  SELECT * INTO d FROM extension_directory WHERE id=(b->>'adviser')::uuid AND org_id<>o AND person<>u;
  IF NOT FOUND OR b->'consent' IS DISTINCT FROM 'true'::jsonb THEN RAISE EXCEPTION 'denied'; END IF;
  k:=gen_random_uuid();
  INSERT INTO consent(org_id,account_id,recipient_id,purpose,policy_version,expires_at)
  VALUES(o,u,d.org_id,'learning:'||k,'pilot-v1',now()+interval '720 hours') RETURNING id INTO c;
  INSERT INTO extension_question VALUES(k,c,d.id,topic,b->>'language',b->>'message',NULL);
  response:=to_jsonb(k);
 ELSIF op IN ('answer','withdraw') THEN
  k:=(b->>'ticket')::uuid;
  SELECT * INTO q FROM extension_question WHERE id=k FOR UPDATE;
  IF NOT FOUND OR q.answer IS NOT NULL THEN RAISE EXCEPTION 'denied'; END IF;
  IF op='withdraw' THEN
   UPDATE consent SET revoked_at=now() WHERE id=q.consent_id AND org_id=o AND account_id=u AND revoked_at IS NULL;
   IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
  ELSE
   IF NOT EXISTS(SELECT FROM extension_inbox WHERE id=k AND person=u AND org_id=o) THEN RAISE EXCEPTION 'denied'; END IF;
   UPDATE extension_question SET answer=b->>'message' WHERE id=k;
   UPDATE consent SET revoked_at=now() WHERE id=q.consent_id;
  END IF;
 ELSE RAISE EXCEPTION 'denied';
 END IF;
 INSERT INTO learning_command VALUES(o,u,req,hash_in,response);
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(o,u,op,'learning',k);
 RETURN response;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION learning_book(),learning_action(uuid,text,jsonb) TO ifarm_runtime;
SET LOCAL search_path=public;
