SET LOCAL search_path=ifarm,public;
CREATE TABLE land_entry (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL REFERENCES organisation(id),
 field_id uuid NOT NULL,
 actor_id uuid NOT NULL REFERENCES account(id),
 happened date NOT NULL,
 kind text NOT NULL CHECK(kind IN ('soil','irrigation','planting','harvest','inspection','other')),
 notes label NOT NULL, ph numeric CHECK(ph BETWEEN 0 AND 14), litres qty,
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(org_id,field_id) REFERENCES field(org_id,id),
 CHECK((kind='soil')=(ph IS NOT NULL) AND (kind='irrigation')=(litres IS NOT NULL))
);
CREATE INDEX ON land_entry(org_id,field_id,happened DESC);
CREATE TABLE land_evidence (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 org_id uuid NOT NULL REFERENCES organisation(id),
 field_id uuid NOT NULL, document_id uuid NOT NULL UNIQUE,
 caption label NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(org_id,field_id) REFERENCES field(org_id,id),
 FOREIGN KEY(org_id,document_id) REFERENCES document(org_id,id)
);
CREATE INDEX ON land_evidence(org_id,field_id);
ALTER TABLE land_entry ENABLE ROW LEVEL SECURITY;
ALTER TABLE land_evidence ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER entry_audit AFTER INSERT ON land_entry FOR EACH ROW EXECUTE FUNCTION record_change();
CREATE TRIGGER evidence_audit AFTER INSERT ON land_evidence FOR EACH ROW EXECUTE FUNCTION record_change();

CREATE FUNCTION field_access(k uuid,owner_only boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF NOT allowed(CASE WHEN owner_only THEN ARRAY['owner'] ELSE ARRAY['owner','manager'] END)
 OR NOT EXISTS(SELECT FROM field WHERE id=k AND org_id=current_org()) THEN RAISE EXCEPTION 'denied'; END IF;
END$$;
CREATE FUNCTION land_overview() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,public,pg_temp AS $$
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) THEN RAISE EXCEPTION 'denied'; END IF;
 RETURN jsonb_build_object('sites',ARRAY(
 SELECT jsonb_build_object('id',s.id,'name',s.name,'village',f.village,'district',d.name,
 'lon',ST_X(s.position::geometry),'lat',ST_Y(s.position::geometry))
 FROM site s JOIN farm f ON f.id=s.farm_id JOIN district d ON f.district_id=d.id
 WHERE s.org_id=current_org() ORDER BY s.name,s.id),
 'fields',ARRAY(
 SELECT jsonb_build_object('id',id,'name',name,'site',site_id,'revision',revision,'hectares',area_ha,
 'estimated',estimated,'geometry',ST_AsGeoJSON(boundary,12)::jsonb)
 FROM field WHERE org_id=current_org() ORDER BY name,id));
END$$;
CREATE FUNCTION map_field(s uuid,k uuid,rev bigint,title text,shape jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,public,pg_temp AS $$
DECLARE g geometry; area numeric; origin geography; result field;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) THEN RAISE EXCEPTION 'denied'; END IF;
 SELECT position INTO origin FROM site WHERE id=s AND org_id=current_org();
 IF NOT FOUND THEN RAISE EXCEPTION 'denied'; END IF;
 g:=ST_SetSRID(ST_GeomFromGeoJSON(shape),4326);
 IF GeometryType(g)<>'POLYGON' OR NOT ST_IsValid(g) OR ST_IsEmpty(g) OR
 EXISTS(SELECT FROM ST_DumpPoints(g) pt WHERE NOT ST_DWithin(origin,pt.geom::geography,50000))
 THEN RAISE EXCEPTION 'invalid boundary' USING ERRCODE='22023'; END IF;
 area:=round((ST_Area(g::geography)/10000)::numeric,4);
 IF area<=0 THEN RAISE EXCEPTION 'invalid boundary' USING ERRCODE='22023'; END IF;
 IF k IS NULL THEN
  INSERT INTO field(org_id,site_id,name,area_ha,estimated,boundary)
  VALUES(current_org(),s,title,area,false,ST_Multi(g)) RETURNING * INTO result;
 ELSE
  PERFORM field_access(k);
  UPDATE field SET name=title,area_ha=area,estimated=false,boundary=ST_Multi(g),revision=revision+1
  WHERE id=k AND org_id=current_org() AND site_id=s AND revision=rev RETURNING * INTO result;
  IF NOT FOUND THEN RAISE EXCEPTION 'stale field'; END IF;
 END IF;
 RETURN jsonb_build_object('id',result.id,'hectares',result.area_ha,'revision',result.revision);
END$$;
CREATE FUNCTION land_history(k uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 PERFORM field_access(k);
 RETURN jsonb_build_object('entries',ARRAY(
 SELECT jsonb_build_object('kind',kind,'day',happened,'notes',notes,'ph',ph,'litres',litres,'id',id)
 FROM land_entry WHERE field_id=k AND org_id=current_org() ORDER BY happened DESC,created_at DESC),
 'files',ARRAY(SELECT jsonb_build_object('id',id,'caption',caption) FROM land_evidence
 WHERE field_id=k AND org_id=current_org() AND allowed(ARRAY['owner']) ORDER BY created_at DESC));
END$$;
CREATE FUNCTION record_land(k uuid,day_in date,kind_in text,note_in text,ph_in numeric,litres_in numeric) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE result uuid;
BEGIN
 PERFORM field_access(k);
 IF day_in>(now() AT TIME ZONE 'Africa/Maseru')::date THEN RAISE EXCEPTION 'future date' USING ERRCODE='22023'; END IF;
 INSERT INTO land_entry(org_id,field_id,actor_id,happened,kind,notes,ph,litres)
 VALUES(current_org(),k,actor(),day_in,kind_in,note_in,ph_in,litres_in) RETURNING id INTO result;
 RETURN result;
END$$;
CREATE FUNCTION attach_land(k uuid,title text,storage uuid,checksum text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE doc uuid; result uuid;
BEGIN
 PERFORM field_access(k,true);
 INSERT INTO document(org_id,object_key,sha256,media_type,uploaded_by)
 VALUES(current_org(),storage::text,checksum,'application/pdf',actor()) RETURNING id INTO doc;
 INSERT INTO land_evidence(org_id,field_id,document_id,caption)
 VALUES(current_org(),k,doc,title) RETURNING id INTO result;
 RETURN result;
END$$;
CREATE FUNCTION find_land_file(k uuid,file_id uuid) RETURNS TABLE(storage uuid,checksum text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 PERFORM field_access(k,true);
 RETURN QUERY SELECT d.object_key::uuid,d.sha256::text FROM land_evidence e JOIN document d ON d.id=e.document_id
 WHERE e.id=file_id AND e.field_id=k AND e.org_id=current_org();
END$$;
CREATE FUNCTION forecast_field(k uuid,crop text,variety_in text,planted_on date,amount_in numeric,first_day date,last_day date)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE cycle uuid; result uuid;
BEGIN
 PERFORM field_access(k);
 IF first_day<planted_on THEN RAISE EXCEPTION 'dates' USING ERRCODE='22023'; END IF;
 INSERT INTO season(org_id,field_id,product_id,variety,planted) SELECT current_org(),k,id,variety_in,planted_on
 FROM product WHERE code=crop AND category IN ('grain','vegetable') RETURNING id INTO cycle;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown crop'; END IF;
 INSERT INTO forecast(org_id,season_id,amount,available_from,available_to,method) VALUES(current_org(),cycle,amount_in,first_day,last_day,'farmer estimate') RETURNING id INTO result;
 RETURN result;
END$$;
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
GRANT EXECUTE ON FUNCTION land_overview(),map_field(uuid,uuid,bigint,text,jsonb),land_history(uuid),
 record_land(uuid,date,text,text,numeric,numeric),attach_land(uuid,text,uuid,text),find_land_file(uuid,uuid),
 forecast_field(uuid,text,text,date,numeric,date,date) TO ifarm_runtime;
SET LOCAL search_path=public;
