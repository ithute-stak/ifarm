SET LOCAL search_path=ifarm,public;

-- This inbox is a live view, separate from the external delivery outbox.
CREATE TABLE inbox_read (
 org_id uuid REFERENCES organisation,
 person uuid REFERENCES account,
 item text CHECK(length(item) BETWEEN 1 AND 180),
 read_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(org_id,person,item)
);
ALTER TABLE inbox_read ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION inbox_items() RETURNS TABLE(
 item text,category text,destination text,message text,due date,priority integer
) LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE
 o uuid:=current_org(); today date:=(now() AT TIME ZONE 'Africa/Maseru')::date;
 manager boolean:=allowed(ARRAY['owner','manager']);
 trader boolean:=allowed(ARRAY['owner','buyer']);
BEGIN
 IF NOT allowed(NULL) OR NOT EXISTS(SELECT FROM login_profile WHERE person=actor())
 THEN RAISE EXCEPTION 'denied'; END IF;

 IF manager OR trader THEN
  RETURN QUERY
   SELECT 'order/'||s.id||'/'||s.state,'Orders','Orders',
    CASE WHEN s.state='held' AND s.org_id=o THEN 'New reservation. Confirm or cancel'
         WHEN s.state='held' THEN 'Reservation awaiting confirmation'
         WHEN s.state='confirmed' AND s.org_id=o THEN 'Prepare for collection'
         WHEN s.state='confirmed' THEN 'Arrange collection with the seller'
         ELSE 'Order '||s.state END ||' · '||left(s.id::text,8),
    CASE WHEN s.state='held' THEN (s.hold_until AT TIME ZONE 'Africa/Maseru')::date
         WHEN s.state='confirmed' THEN (s.collect_by AT TIME ZONE 'Africa/Maseru')::date END,
    CASE WHEN s.state IN ('held','disputed') THEN 1 WHEN s.state='confirmed' THEN 2 ELSE 3 END
   FROM sale s WHERE ((manager AND s.org_id=o) OR s.buyer_id=o)
    AND (s.state<>'held' OR s.hold_until>now())
    AND (s.state IN ('held','confirmed','disputed') OR coalesce(s.collected_at,s.created_at)>now()-interval '30 days');

  RETURN QUERY SELECT 'review/'||r.id,'Reviews','Orders',
   CASE WHEN r.sale_id IS NULL THEN 'New carrier review' ELSE 'New farm review' END
    ||' · '||left(coalesce(r.sale_id,r.booking_id)::text,8),NULL::date,3
   FROM trade_review r WHERE r.provider=o AND r.created_at>now()-interval '30 days';
 END IF;

 IF manager THEN
  RETURN QUERY SELECT 'stock/'||a.id||'/'||a.packs::text,'Stock','Farm',
   CASE WHEN a.packs=0 THEN 'No packs available' ELSE 'Low stock · '||a.packs::text||' packs available' END
    ||' · '||p.name||' · '||l.code,NULL::date,2
   FROM available a JOIN lot l ON l.id=a.lot_id JOIN product p ON p.id=a.product_id
   WHERE a.org_id=o AND a.packs BETWEEN 0 AND 5;

  RETURN QUERY SELECT 'plant/'||s.id||'/'||s.planted::text,'Crops','Crops',
   'Planned planting · '||p.name||' · '||f.name,s.planted,2
   FROM season s JOIN field f ON f.id=s.field_id JOIN product p ON p.id=s.product_id
   WHERE s.org_id=o AND s.finished IS NULL AND s.planted BETWEEN today AND today+6;

  RETURN QUERY SELECT 'harvest/'||x.id,'Crops','Crops',
   'Expected harvest window · '||p.name||' · '||f.name,x.available_from,2
   FROM season s JOIN field f ON f.id=s.field_id JOIN product p ON p.id=s.product_id
   JOIN LATERAL (SELECT * FROM forecast WHERE season_id=s.id ORDER BY created_at DESC,id LIMIT 1) x ON true
   WHERE s.org_id=o AND s.finished IS NULL AND x.available_from<=today+6 AND x.available_to>=today
    AND NOT EXISTS(SELECT FROM production_run pr WHERE pr.season_id=s.id);
 END IF;

 IF manager OR allowed(ARRAY['worker']) THEN
  RETURN QUERY SELECT 'weather/'||w.id||'/'||coalesce(p.changed,0),'Weather','Weather',
   'Forecast threshold · '||s.name||' · '||concat_ws(', ',
    CASE WHEN w.low<=coalesce(p.cold,0) THEN 'cold' END,
    CASE WHEN w.high>=coalesce(p.heat,35) THEN 'heat' END,
    CASE WHEN w.precipitation>=coalesce(p.wet,25) THEN 'rain' END,
    CASE WHEN w.wind>=coalesce(p.wind,50) THEN 'wind' END),w.day,1
   FROM weather_current w JOIN site s ON s.id=w.site_id LEFT JOIN weather_policy p ON p.site_id=s.id
   WHERE s.org_id=o AND can_record(s.id) AND w.day BETWEEN today AND today+6
    AND w.saved_at>now()-interval '24 hours'
    AND (w.low<=coalesce(p.cold,0) OR w.high>=coalesce(p.heat,35)
      OR w.precipitation>=coalesce(p.wet,25) OR w.wind>=coalesce(p.wind,50))
    AND NOT EXISTS(SELECT FROM weather_seen a WHERE a.forecast_id=w.id AND a.person=actor()
      AND a.policy_version=coalesce(p.changed,0));
 END IF;

 IF trader THEN
  RETURN QUERY SELECT 'care/'||e.id||'/'||CASE WHEN e.follow_up<today THEN 'late' ELSE 'soon' END,
   'Animal care','Animal health',initcap(e.kind)||' follow-up · '||a.passport_no,e.follow_up,1
   FROM ownership h JOIN animal a ON a.id=h.animal_id JOIN LATERAL (
    SELECT DISTINCT ON (kind) id,kind,follow_up FROM animal_event WHERE animal_id=a.id
     AND kind IN ('vaccination','treatment','examination')
     ORDER BY kind,event_date DESC,created_at DESC,id) e ON true
   WHERE h.owner_id=o AND h.ends_at IS NULL AND e.follow_up<=today+6;

  RETURN QUERY SELECT 'booking/'||j.id||'/'||j.state,'Transport','Logistics',
    'Transport '||j.state||' · '||r.name||' · '||left(j.id::text,8),
    CASE WHEN j.state IN ('requested','accepted') THEN (j.starts_at AT TIME ZONE 'Africa/Maseru')::date END,2
   FROM booking j JOIN resource r ON r.id=j.resource_id WHERE o IN (j.customer_id,j.org_id)
    AND j.sale_id IS NOT NULL AND (j.state IN ('requested','accepted','active')
     OR coalesce(j.finished_at,j.created_at)>now()-interval '30 days');

  RETURN QUERY SELECT 'quote/'||b.id||'/'||CASE WHEN b.amount IS NULL THEN 'invite' ELSE 'bid' END,
   'Transport','Logistics',CASE WHEN b.amount IS NULL THEN 'Delivery quote requested' ELSE 'Carrier quote received' END
   ||' · '||r.name||' · '||left(b.id::text,8),(c.starts_at AT TIME ZONE 'Africa/Maseru')::date,2
   FROM freight_bid b JOIN resource r ON r.id=b.vehicle JOIN freight_call c ON c.id=b.call_id
    JOIN sale s ON s.id=c.sale_id
   WHERE NOT c.closed AND c.starts_at>now() AND NOT b.withdrawn AND r.listed AND
    ((b.amount IS NULL AND r.org_id=o) OR (b.amount IS NOT NULL AND s.buyer_id=o));

  RETURN QUERY SELECT 'escrow/'||e.id||'/'||e.state,'Payments','Logistics',
   'Simulated payment · '||e.state||' · '||left(e.id::text,8),NULL::date,2
   FROM demo_escrow e WHERE e.buyer=o AND (e.state IN ('held','review') OR e.changed_at>now()-interval '30 days');

  RETURN QUERY SELECT 'share/'||a.line_id||'/'||e.state,'Payments','Logistics',
   'Simulated share · '||e.state||' · '||left(coalesce(a.sale_id,e.booking_id)::text,8),NULL::date,2
   FROM demo_allocation a JOIN demo_escrow e ON e.id=a.escrow_id WHERE a.recipient=o
    AND (e.state IN ('held','review') OR e.changed_at>now()-interval '30 days');

  RETURN QUERY SELECT 'case/'||e.id||'/'||coalesce(d.resolved_at::text,d.reason),'Disputes','Logistics',
    CASE WHEN d.resolved_at IS NOT NULL THEN 'Dispute decision available'
     WHEN e.buyer=o THEN 'Dispute under review' ELSE 'Independent review pending' END
    ||' · '||left(e.id::text,8),NULL::date,1
   FROM delivery_dispute d JOIN demo_escrow e ON e.id=d.escrow_id
   WHERE (e.buyer=o AND (d.resolved_at IS NULL OR d.resolved_at>now()-interval '30 days'))
    OR (d.resolved_at IS NULL AND can_review(e.id));
 END IF;
END$$;

CREATE FUNCTION inbox(mark_ids text[]) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE o uuid:=current_org(); u uuid:=actor();
BEGIN
 IF cardinality(mark_ids)>100 THEN RAISE EXCEPTION 'denied'; END IF;
 IF cardinality(mark_ids)>0 THEN
  INSERT INTO inbox_read(org_id,person,item)
   SELECT o,u,i.item FROM inbox_items() i WHERE i.item=ANY(mark_ids) ON CONFLICT DO NOTHING;
 END IF;
 RETURN (WITH feed AS MATERIALIZED (
   SELECT i.*,r.read_at IS NOT NULL AS seen FROM inbox_items() i
    LEFT JOIN inbox_read r ON r.org_id=o AND r.person=u AND r.item=i.item
  ), page AS (
   SELECT * FROM feed ORDER BY seen,priority,due NULLS LAST,item LIMIT 100
  )
  SELECT jsonb_build_object('unread',(SELECT count(*) FROM feed WHERE NOT seen),
   'items',ARRAY(SELECT to_jsonb(p) FROM page p ORDER BY seen,priority,due NULLS LAST,item)));
END$$;
REVOKE EXECUTE ON FUNCTION inbox_items(),inbox(text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION inbox(text[]) TO ifarm_runtime;
SET LOCAL search_path=public;
