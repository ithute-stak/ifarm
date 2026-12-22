BEGIN;
CREATE EXTENSION IF NOT EXISTS postgis WITH SCHEMA public;
CREATE SCHEMA ifarm;
SET LOCAL search_path=ifarm,public;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON SCHEMA ifarm FROM PUBLIC;
CREATE DOMAIN qty AS numeric(18,4) CHECK(value>0 AND value<'Infinity'::numeric);
CREATE DOMAIN money_minor AS bigint CHECK(value>=0);
CREATE DOMAIN geo AS geography(Point,4326);
CREATE DOMAIN label AS text CHECK(btrim(value)<>'');


-- Identity and geography
CREATE TABLE account (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    issuer label NOT NULL,
    subject label NOT NULL,
    locale text NOT NULL DEFAULT 'st',
    enabled boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(issuer,subject)
);
COMMENT ON TABLE account IS 'Human or service principal linked to the identity provider.';
CREATE TABLE organisation (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name label NOT NULL,
    kind label NOT NULL,
    country char(2) NOT NULL DEFAULT 'LS',
    timezone label NOT NULL DEFAULT 'Africa/Maseru',
    currency char(3) NOT NULL DEFAULT 'LSL',
    active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE organisation IS 'Tenant for a farm business, household, buyer, laboratory or cooperative.';
CREATE TABLE membership (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    account_id uuid NOT NULL,
    role_code text NOT NULL CHECK(role_code IN ('owner','manager','worker','buyer','vet','researcher','finance','viewer')),
    revoked_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (account_id) REFERENCES account(id),
    UNIQUE(org_id,account_id,role_code)
);
COMMENT ON TABLE membership IS 'One active role assignment per person, organisation and role.';
CREATE INDEX ON membership (account_id);
CREATE TABLE district (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    country char(2) NOT NULL,
    name label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(country,name)
);
COMMENT ON TABLE district IS 'Reference district, scoped by country code.';
INSERT INTO district(country,name) SELECT 'LS',unnest(ARRAY['Maseru','Berea','Leribe','Botha-Bothe','Mafeteng','Mohale''s Hoek','Quthing','Qacha''s Nek','Mokhotlong','Thaba-Tseka']);
CREATE TABLE document (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    object_key label NOT NULL UNIQUE,
    sha256 char(64) NOT NULL,
    media_type label NOT NULL,
    retain_until date,
    uploaded_by uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (uploaded_by) REFERENCES account(id)
);
COMMENT ON TABLE document IS 'Private object reference and checksum. Keep file bytes in object storage.';
CREATE INDEX ON document (uploaded_by);
CREATE TABLE consent (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    account_id uuid NOT NULL,
    recipient_id uuid NOT NULL,
    purpose label NOT NULL,
    policy_version label NOT NULL,
    expires_at timestamptz NOT NULL,
    revoked_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (account_id) REFERENCES account(id),
    FOREIGN KEY (recipient_id) REFERENCES organisation(id)
);
COMMENT ON TABLE consent IS 'Purpose-specific permission and withdrawal history.';
CREATE INDEX ON consent (account_id);
CREATE INDEX ON consent (recipient_id);
CREATE TABLE farm (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    name label NOT NULL,
    district_id uuid NOT NULL,
    village label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (district_id) REFERENCES district(id),
    UNIQUE(org_id,name)
);
COMMENT ON TABLE farm IS 'Farm business unit with several physical locations.';
CREATE INDEX ON farm (district_id);
CREATE TABLE site (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    farm_id uuid NOT NULL,
    name label NOT NULL,
    position geo NOT NULL,
    accuracy_m numeric CHECK(accuracy_m>=0),
    revision bigint NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,farm_id) REFERENCES farm(org_id,id)
);
COMMENT ON TABLE site IS 'Private site coordinates and precision of capture.';
CREATE INDEX ON site (org_id,farm_id);
CREATE TABLE site_assignment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    site_id uuid NOT NULL,
    membership_id uuid NOT NULL,
    ends_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,site_id) REFERENCES site(org_id,id),
    FOREIGN KEY (org_id,membership_id) REFERENCES membership(org_id,id),
    UNIQUE(org_id,site_id,membership_id)
);
COMMENT ON TABLE site_assignment IS 'Site-specific worker scope.';
CREATE INDEX ON site_assignment (org_id,site_id);
CREATE INDEX ON site_assignment (org_id,membership_id);
CREATE TABLE pickup (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    site_id uuid NOT NULL,
    area_name label NOT NULL,
    centre geo NOT NULL,
    directions text,
    hours text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,site_id) REFERENCES site(org_id,id)
);
COMMENT ON TABLE pickup IS 'Seller-approved approximate public meeting area. Exact directions stay private.';
CREATE INDEX ON pickup (org_id,site_id);
CREATE INDEX ON pickup USING gist(centre);

-- Crops and production
CREATE TABLE product (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    code label NOT NULL UNIQUE,
    name label NOT NULL,
    base_unit text NOT NULL CHECK(base_unit IN ('each','kg','litre','metre','bale')),
    category label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE product IS 'Stock base units are fixed per product.';
INSERT INTO product(code,name,base_unit,category) VALUES ('EGG','Chicken eggs','each','poultry'),('MAIZE','Maize','kg','grain'),('CABBAGE','Cabbage','each','vegetable'),('MILK','Milk','litre','dairy'),('WOOL','Wool','kg','fibre');
CREATE TABLE field (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    site_id uuid NOT NULL,
    name label NOT NULL,
    area_ha qty NOT NULL,
    estimated boolean NOT NULL,
    boundary geometry(MultiPolygon,4326),
    revision bigint NOT NULL DEFAULT 1,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,site_id) REFERENCES site(org_id,id),
    CHECK(boundary IS NULL OR (ST_IsValid(boundary) AND NOT ST_IsEmpty(boundary)))
);
COMMENT ON TABLE field IS 'Measured or estimated land parcel.';
CREATE INDEX ON field (org_id,site_id);
CREATE INDEX ON field USING gist(boundary);
CREATE TABLE season (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    field_id uuid NOT NULL,
    product_id uuid NOT NULL,
    variety label NOT NULL,
    planted date NOT NULL,
    finished date,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,field_id) REFERENCES field(org_id,id),
    FOREIGN KEY (product_id) REFERENCES product(id),
    CHECK(finished>=planted)
);
COMMENT ON TABLE season IS 'One crop cycle on one parcel.';
CREATE INDEX ON season (org_id,field_id);
CREATE INDEX ON season (product_id);
CREATE TABLE forecast (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    season_id uuid NOT NULL,
    amount qty NOT NULL,
    available_from date NOT NULL,
    available_to date NOT NULL,
    method label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,season_id) REFERENCES season(org_id,id),
    CHECK(available_to>=available_from)
);
COMMENT ON TABLE forecast IS 'A dated expectation, never physical stock.';
CREATE INDEX ON forecast (org_id,season_id);
CREATE TABLE field_activity (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    season_id uuid NOT NULL,
    kind label NOT NULL,
    performed_on date NOT NULL,
    notes text,
    recorded_by uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,season_id) REFERENCES season(org_id,id),
    FOREIGN KEY (recorded_by) REFERENCES account(id)
);
COMMENT ON TABLE field_activity IS 'Inputs, irrigation, pest observations or field work.';
CREATE INDEX ON field_activity (org_id,season_id);
CREATE INDEX ON field_activity (recorded_by);
CREATE TABLE harvest (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    season_id uuid NOT NULL,
    weighed_on date NOT NULL,
    quantity qty NOT NULL,
    moisture_pct numeric CHECK(moisture_pct BETWEEN 0 AND 100),
    document_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,season_id) REFERENCES season(org_id,id),
    FOREIGN KEY (org_id,document_id) REFERENCES document(org_id,id)
);
COMMENT ON TABLE harvest IS 'Measured production before grading and lot release.';
CREATE INDEX ON harvest (org_id,season_id);
CREATE INDEX ON harvest (org_id,document_id);
CREATE TABLE flock (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    site_id uuid NOT NULL,
    species label NOT NULL,
    name label NOT NULL,
    started date NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,site_id) REFERENCES site(org_id,id)
);
COMMENT ON TABLE flock IS 'Flock or herd at a private site.';
CREATE INDEX ON flock (org_id,site_id);
CREATE TABLE flock_day (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    flock_id uuid NOT NULL,
    day date NOT NULL,
    birds integer NOT NULL,
    layers integer NOT NULL,
    deaths integer NOT NULL,
    eggs integer NOT NULL,
    feed_kg numeric(12,3),
    recorded_by uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,flock_id) REFERENCES flock(org_id,id),
    FOREIGN KEY (recorded_by) REFERENCES account(id),
    UNIQUE(org_id,flock_id,day),CHECK(layers BETWEEN 0 AND birds AND deaths>=0 AND eggs>=0 AND feed_kg>=0)
);
COMMENT ON TABLE flock_day IS 'Daily census, feed and gross egg count. Publication requires a stock event.';
CREATE INDEX ON flock_day (org_id,flock_id);
CREATE INDEX ON flock_day (recorded_by);

-- Inventory and trade
CREATE TABLE lot (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    site_id uuid NOT NULL,
    product_id uuid NOT NULL,
    code label NOT NULL,
    grade text,
    harvest_id uuid,
    flock_id uuid,
    status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','released','restricted','expired','closed')),
    expires_at timestamptz,
    revision bigint NOT NULL DEFAULT 0,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,site_id) REFERENCES site(org_id,id),
    FOREIGN KEY (product_id) REFERENCES product(id),
    FOREIGN KEY (org_id,harvest_id) REFERENCES harvest(org_id,id),
    FOREIGN KEY (org_id,flock_id) REFERENCES flock(org_id,id),
    UNIQUE(org_id,code),CHECK(num_nonnulls(harvest_id,flock_id)<=1)
);
COMMENT ON TABLE lot IS 'Saleable batch. Quantity is calculated from the event ledger.';
CREATE INDEX ON lot (org_id,site_id);
CREATE INDEX ON lot (product_id);
CREATE INDEX ON lot (org_id,harvest_id);
CREATE INDEX ON lot (org_id,flock_id);
CREATE TABLE stock_event (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    lot_id uuid NOT NULL,
    event_key uuid NOT NULL,
    actor_id uuid NOT NULL,
    kind text NOT NULL,
    delta numeric(18,4) NOT NULL,
    occurred_at timestamptz NOT NULL,
    reason text,
    original_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,lot_id) REFERENCES lot(org_id,id),
    FOREIGN KEY (actor_id) REFERENCES account(id),
    UNIQUE(org_id,event_key),UNIQUE(org_id,lot_id,id),FOREIGN KEY(org_id,lot_id,original_id) REFERENCES stock_event(org_id,lot_id,id),CHECK(abs(delta)<'Infinity'::numeric AND ((kind IN ('opening','production','return') AND delta>0) OR (kind IN ('loss','collection','direct_sale','use') AND delta<0) OR (kind='correction' AND delta<>0 AND original_id IS NOT NULL AND reason IS NOT NULL)))
);
COMMENT ON TABLE stock_event IS 'Append-only changes in base units, including offline retries.';
CREATE INDEX ON stock_event (org_id,lot_id);
CREATE INDEX ON stock_event (actor_id);
CREATE UNIQUE INDEX opening_once ON stock_event(lot_id) WHERE kind='opening';
CREATE TABLE restriction (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    lot_id uuid NOT NULL,
    reason label NOT NULL,
    blocked_from timestamptz NOT NULL DEFAULT now(),
    cleared_at timestamptz,
    cleared_by uuid,
    permanent boolean NOT NULL DEFAULT false,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,lot_id) REFERENCES lot(org_id,id),
    FOREIGN KEY (cleared_by) REFERENCES account(id),
    CHECK((cleared_at IS NULL)=(cleared_by IS NULL) AND cleared_at>=blocked_from AND (NOT permanent OR cleared_at IS NULL))
);
COMMENT ON TABLE restriction IS 'Unresolved food safety block or permanent exclusion.';
CREATE INDEX ON restriction (org_id,lot_id);
CREATE INDEX ON restriction (cleared_by);
CREATE TABLE offer (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    lot_id uuid NOT NULL,
    pickup_id uuid NOT NULL,
    pack_name label NOT NULL,
    pack_size qty NOT NULL,
    price_minor money_minor NOT NULL,
    currency char(3) NOT NULL,
    cap_units qty,
    valid_until timestamptz NOT NULL,
    active boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,lot_id) REFERENCES lot(org_id,id),
    FOREIGN KEY (org_id,pickup_id) REFERENCES pickup(org_id,id),
    UNIQUE(org_id,id,lot_id)
);
COMMENT ON TABLE offer IS 'One live price and pack definition per lot. Cap limits remaining units offered.';
CREATE INDEX ON offer (org_id,lot_id);
CREATE INDEX ON offer (org_id,pickup_id);
CREATE UNIQUE INDEX active_offer ON offer(lot_id) WHERE active;
CREATE TABLE demand (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    product_id uuid NOT NULL,
    district_id uuid NOT NULL,
    amount qty NOT NULL,
    grade text,
    needed date NOT NULL,
    state label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (product_id) REFERENCES product(id),
    FOREIGN KEY (district_id) REFERENCES district(id)
);
COMMENT ON TABLE demand IS 'Buyer request for a grade and delivery window.';
CREATE INDEX ON demand (product_id);
CREATE INDEX ON demand (district_id);
CREATE TABLE interest (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    forecast_id uuid NOT NULL,
    demand_id uuid NOT NULL,
    amount qty NOT NULL,
    accepted_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (forecast_id) REFERENCES forecast(id),
    FOREIGN KEY (demand_id) REFERENCES demand(id),
    UNIQUE(forecast_id,demand_id)
);
COMMENT ON TABLE interest IS 'Reviewed bridge between a seller forecast and a buyer request.';
CREATE INDEX ON interest (forecast_id);
CREATE INDEX ON interest (demand_id);
CREATE TABLE sale (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    buyer_id uuid NOT NULL,
    checkout_id uuid NOT NULL,
    request_key uuid NOT NULL,
    currency char(3) NOT NULL,
    state text NOT NULL CHECK(state IN ('held','confirmed','collected','cancelled','expired','disputed')),
    hold_until timestamptz NOT NULL,
    collect_by timestamptz,
    collected_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (buyer_id) REFERENCES organisation(id),
    UNIQUE(buyer_id,request_key),CHECK(org_id<>buyer_id),CHECK((state='collected')=(collected_at IS NOT NULL))
);
COMMENT ON TABLE sale IS 'One seller per order. Shared checkout UUID groups split purchases.';
CREATE INDEX ON sale (buyer_id);
CREATE TABLE sale_line (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    sale_id uuid NOT NULL,
    lot_id uuid NOT NULL,
    offer_id uuid NOT NULL,
    packs integer NOT NULL CHECK(packs>0),
    pack_size qty NOT NULL,
    price_minor money_minor NOT NULL,
    units numeric GENERATED ALWAYS AS (packs*pack_size) STORED,
    total_minor numeric GENERATED ALWAYS AS (packs::numeric*price_minor) STORED,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,sale_id) REFERENCES sale(org_id,id),
    FOREIGN KEY (org_id,lot_id) REFERENCES lot(org_id,id),
    FOREIGN KEY (org_id,offer_id) REFERENCES offer(org_id,id),
    FOREIGN KEY(org_id,offer_id,lot_id) REFERENCES offer(org_id,id,lot_id),UNIQUE(sale_id,offer_id)
);
COMMENT ON TABLE sale_line IS 'Price and conversion snapshot. Active lines reserve physical units.';
CREATE INDEX ON sale_line (org_id,sale_id);
CREATE INDEX ON sale_line (org_id,lot_id);
CREATE INDEX ON sale_line (org_id,offer_id);
CREATE TABLE receipt (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    sale_id uuid NOT NULL,
    confirmed_by uuid NOT NULL,
    receipt_no label NOT NULL,
    document_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,sale_id) REFERENCES sale(org_id,id),
    FOREIGN KEY (confirmed_by) REFERENCES account(id),
    FOREIGN KEY (org_id,document_id) REFERENCES document(org_id,id),
    UNIQUE(sale_id),UNIQUE(org_id,receipt_no)
);
COMMENT ON TABLE receipt IS 'Collection evidence, separate from provider settlement.';
CREATE INDEX ON receipt (org_id,sale_id);
CREATE INDEX ON receipt (confirmed_by);
CREATE INDEX ON receipt (org_id,document_id);
CREATE TABLE dispute (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    sale_id uuid NOT NULL,
    raised_by uuid NOT NULL,
    details label NOT NULL,
    resolved_at timestamptz,
    resolution text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,sale_id) REFERENCES sale(org_id,id),
    FOREIGN KEY (raised_by) REFERENCES account(id)
);
COMMENT ON TABLE dispute IS 'Quantity mismatch, failed handover or other order complaint.';
CREATE INDEX ON dispute (org_id,sale_id);
CREATE INDEX ON dispute (raised_by);

-- Animal registry
CREATE TABLE animal (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    passport_no label NOT NULL UNIQUE,
    species label NOT NULL,
    breed text,
    sex text,
    born date,
    estimated boolean NOT NULL DEFAULT false,
    markings text,
    ended_on date,
    end_reason text,
    created_at timestamptz NOT NULL DEFAULT now(),
    CHECK(ended_on>=born)
);
COMMENT ON TABLE animal IS 'Stable national-scale identity independent of tenant and tags.';
CREATE TABLE animal_tag (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    animal_id uuid NOT NULL,
    issuer label NOT NULL,
    tag label NOT NULL,
    kind label NOT NULL,
    retired_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (animal_id) REFERENCES animal(id),
    UNIQUE(issuer,tag)
);
COMMENT ON TABLE animal_tag IS 'Tag replacement preserves prior identifiers.';
CREATE INDEX ON animal_tag (animal_id);
CREATE TABLE parentage (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    animal_id uuid NOT NULL,
    parent_id uuid NOT NULL,
    relation label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (animal_id) REFERENCES animal(id),
    FOREIGN KEY (parent_id) REFERENCES animal(id),
    UNIQUE(animal_id,parent_id),CHECK(animal_id<>parent_id)
);
COMMENT ON TABLE parentage IS 'Pedigree relationship; check extended cycles at review.';
CREATE INDEX ON parentage (animal_id);
CREATE INDEX ON parentage (parent_id);
CREATE TABLE ownership (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    animal_id uuid NOT NULL,
    owner_id uuid NOT NULL,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz,
    proof_ref label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (animal_id) REFERENCES animal(id),
    FOREIGN KEY (owner_id) REFERENCES organisation(id),
    CHECK(ends_at>starts_at)
);
COMMENT ON TABLE ownership IS 'Custody periods for a permanent passport.';
CREATE INDEX ON ownership (animal_id);
CREATE INDEX ON ownership (owner_id);
CREATE UNIQUE INDEX current_owner ON ownership(animal_id) WHERE ends_at IS NULL;
CREATE TABLE animal_event (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    animal_id uuid NOT NULL,
    source_id uuid NOT NULL,
    kind label NOT NULL,
    event_date date NOT NULL,
    weight_kg qty,
    details text,
    author_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (animal_id) REFERENCES animal(id),
    FOREIGN KEY (source_id) REFERENCES organisation(id),
    FOREIGN KEY (author_id) REFERENCES account(id)
);
COMMENT ON TABLE animal_event IS 'Permanent weight, birth, breeding or inspection record.';
CREATE INDEX ON animal_event (animal_id);
CREATE INDEX ON animal_event (source_id);
CREATE INDEX ON animal_event (author_id);
CREATE TABLE animal_flag (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    animal_id uuid NOT NULL,
    reason label NOT NULL,
    closed_at timestamptz,
    reporter_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (animal_id) REFERENCES animal(id),
    FOREIGN KEY (reporter_id) REFERENCES account(id)
);
COMMENT ON TABLE animal_flag IS 'Unresolved theft, identity, movement or health concern.';
CREATE INDEX ON animal_flag (animal_id);
CREATE INDEX ON animal_flag (reporter_id);
CREATE TABLE animal_listing (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    animal_id uuid NOT NULL,
    seller_id uuid NOT NULL,
    asking_minor money_minor NOT NULL,
    currency char(3) NOT NULL,
    closed_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (animal_id) REFERENCES animal(id),
    FOREIGN KEY (seller_id) REFERENCES organisation(id)
);
COMMENT ON TABLE animal_listing IS 'Live animal advertisement with seller identity.';
CREATE INDEX ON animal_listing (animal_id);
CREATE INDEX ON animal_listing (seller_id);
CREATE UNIQUE INDEX one_animal_listing ON animal_listing(animal_id) WHERE closed_at IS NULL;
CREATE TABLE transfer (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    animal_id uuid NOT NULL,
    seller_id uuid NOT NULL,
    buyer_id uuid NOT NULL,
    seller_confirmed timestamptz,
    buyer_confirmed timestamptz,
    reviewer_id uuid,
    clearance_ref text,
    settlement_ref text,
    completed_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (animal_id) REFERENCES animal(id),
    FOREIGN KEY (seller_id) REFERENCES organisation(id),
    FOREIGN KEY (buyer_id) REFERENCES organisation(id),
    FOREIGN KEY (reviewer_id) REFERENCES account(id),
    CHECK(seller_id<>buyer_id)
);
COMMENT ON TABLE transfer IS 'Reviewed ownership change with independent confirmations.';
CREATE INDEX ON transfer (animal_id);
CREATE INDEX ON transfer (seller_id);
CREATE INDEX ON transfer (buyer_id);
CREATE INDEX ON transfer (reviewer_id);
CREATE TABLE auction (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    animal_listing_id uuid NOT NULL,
    opens_at timestamptz NOT NULL,
    closes_at timestamptz NOT NULL,
    reserve_minor money_minor NOT NULL,
    step_minor money_minor NOT NULL CHECK(step_minor>0),
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (animal_listing_id) REFERENCES animal_listing(id),
    CHECK(closes_at>opens_at)
);
COMMENT ON TABLE auction IS 'Timed future sale of one animal listing.';
CREATE INDEX ON auction (animal_listing_id);
CREATE TABLE bid (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    auction_id uuid NOT NULL,
    bidder_id uuid NOT NULL,
    amount_minor money_minor NOT NULL,
    request_key uuid NOT NULL UNIQUE,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (auction_id) REFERENCES auction(id),
    FOREIGN KEY (bidder_id) REFERENCES organisation(id)
);
COMMENT ON TABLE bid IS 'Timestamped bidder offer in the listing currency.';
CREATE INDEX ON bid (auction_id);
CREATE INDEX ON bid (bidder_id);

-- Health and referrals
CREATE TABLE professional (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    account_id uuid NOT NULL,
    specialty label NOT NULL,
    issuer label NOT NULL,
    licence label NOT NULL,
    valid_to date NOT NULL,
    verified_by uuid,
    document_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (account_id) REFERENCES account(id),
    FOREIGN KEY (verified_by) REFERENCES account(id),
    FOREIGN KEY (org_id,document_id) REFERENCES document(org_id,id),
    UNIQUE(issuer,licence)
);
COMMENT ON TABLE professional IS 'Credential record pending independent validation.';
CREATE INDEX ON professional (account_id);
CREATE INDEX ON professional (verified_by);
CREATE INDEX ON professional (org_id,document_id);
CREATE TABLE clinic_slot (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    professional_id uuid NOT NULL,
    position geo NOT NULL,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz NOT NULL,
    fee_minor money_minor NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,professional_id) REFERENCES professional(org_id,id),
    CHECK(ends_at>starts_at)
);
COMMENT ON TABLE clinic_slot IS 'Service point and visit availability for a professional.';
CREATE INDEX ON clinic_slot (org_id,professional_id);
CREATE INDEX ON clinic_slot USING gist(position);
CREATE TABLE health_case (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    animal_id uuid,
    field_id uuid,
    flock_id uuid,
    observations label NOT NULL,
    priority label NOT NULL,
    closed_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (animal_id) REFERENCES animal(id),
    FOREIGN KEY (org_id,field_id) REFERENCES field(org_id,id),
    FOREIGN KEY (org_id,flock_id) REFERENCES flock(org_id,id),
    CHECK(num_nonnulls(animal_id,field_id,flock_id)=1)
);
COMMENT ON TABLE health_case IS 'One subject per animal, crop or flock case.';
CREATE INDEX ON health_case (animal_id);
CREATE INDEX ON health_case (org_id,field_id);
CREATE INDEX ON health_case (org_id,flock_id);
CREATE TABLE referral (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    health_case_id uuid NOT NULL,
    professional_id uuid NOT NULL,
    consent_id uuid NOT NULL,
    expires_at timestamptz NOT NULL,
    withdrawn_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (health_case_id) REFERENCES health_case(id),
    FOREIGN KEY (professional_id) REFERENCES professional(id),
    FOREIGN KEY (consent_id) REFERENCES consent(id)
);
COMMENT ON TABLE referral IS 'Time-limited case sharing bridge to a qualified provider.';
CREATE INDEX ON referral (health_case_id);
CREATE INDEX ON referral (professional_id);
CREATE INDEX ON referral (consent_id);
CREATE TABLE appointment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    referral_id uuid NOT NULL,
    clinic_slot_id uuid NOT NULL,
    state label NOT NULL,
    visit_notes text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (referral_id) REFERENCES referral(id),
    FOREIGN KEY (org_id,clinic_slot_id) REFERENCES clinic_slot(org_id,id)
);
COMMENT ON TABLE appointment IS 'Booking with a provider via the approved referral.';
CREATE INDEX ON appointment (referral_id);
CREATE INDEX ON appointment (org_id,clinic_slot_id);
CREATE TABLE care_plan (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    referral_id uuid NOT NULL,
    document_id uuid NOT NULL,
    review_on date,
    issued_at timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (referral_id) REFERENCES referral(id),
    FOREIGN KEY (org_id,document_id) REFERENCES document(org_id,id)
);
COMMENT ON TABLE care_plan IS 'Professional instructions stored in a signed restricted document.';
CREATE INDEX ON care_plan (referral_id);
CREATE INDEX ON care_plan (org_id,document_id);
CREATE TABLE supply_item (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    name label NOT NULL,
    manufacturer label NOT NULL,
    approval_ref label NOT NULL,
    requires_authorisation boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE supply_item IS 'Reviewed catalogue of veterinary products and farm inputs.';
CREATE TABLE supply_batch (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    supply_item_id uuid NOT NULL,
    lot_id uuid NOT NULL,
    batch_code label NOT NULL,
    expires_on date NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (supply_item_id) REFERENCES supply_item(id),
    FOREIGN KEY (org_id,lot_id) REFERENCES lot(org_id,id),
    UNIQUE(org_id,supply_item_id,batch_code)
);
COMMENT ON TABLE supply_batch IS 'Supplier batch traceability with expiry and inventory link.';
CREATE INDEX ON supply_batch (supply_item_id);
CREATE INDEX ON supply_batch (org_id,lot_id);
CREATE TABLE treatment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    health_case_id uuid NOT NULL,
    care_plan_id uuid NOT NULL,
    supply_item_id uuid,
    batch_ref text,
    performed_at timestamptz NOT NULL,
    recorded_by uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,health_case_id) REFERENCES health_case(org_id,id),
    FOREIGN KEY (org_id,care_plan_id) REFERENCES care_plan(org_id,id),
    FOREIGN KEY (supply_item_id) REFERENCES supply_item(id),
    FOREIGN KEY (recorded_by) REFERENCES account(id)
);
COMMENT ON TABLE treatment IS 'Actual administration or vaccination history.';
CREATE INDEX ON treatment (org_id,health_case_id);
CREATE INDEX ON treatment (org_id,care_plan_id);
CREATE INDEX ON treatment (supply_item_id);
CREATE INDEX ON treatment (recorded_by);
CREATE TABLE treatment_block (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    treatment_id uuid NOT NULL,
    restriction_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,treatment_id) REFERENCES treatment(org_id,id),
    FOREIGN KEY (org_id,restriction_id) REFERENCES restriction(org_id,id),
    UNIQUE(treatment_id,restriction_id)
);
COMMENT ON TABLE treatment_block IS 'Trace from a treatment to each affected lot restriction.';
CREATE INDEX ON treatment_block (org_id,treatment_id);
CREATE INDEX ON treatment_block (org_id,restriction_id);

-- Research and extension
CREATE TABLE study (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    title label NOT NULL,
    protocol label NOT NULL,
    lead_id uuid NOT NULL,
    review_date date NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (lead_id) REFERENCES account(id)
);
COMMENT ON TABLE study IS 'Research question, versioned method and accountable lead.';
CREATE INDEX ON study (lead_id);
CREATE TABLE enrolment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    study_id uuid NOT NULL,
    consent_id uuid NOT NULL,
    participant_code label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (study_id) REFERENCES study(id),
    FOREIGN KEY (consent_id) REFERENCES consent(id),
    UNIQUE(study_id,participant_code),UNIQUE(study_id,consent_id)
);
COMMENT ON TABLE enrolment IS 'Cross-organisation link requiring purpose-specific research consent.';
CREATE INDEX ON enrolment (study_id);
CREATE INDEX ON enrolment (consent_id);
CREATE TABLE sample (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    field_id uuid NOT NULL,
    reference label NOT NULL UNIQUE,
    lab_id uuid NOT NULL,
    consent_id uuid NOT NULL,
    kind label NOT NULL,
    collected_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,field_id) REFERENCES field(org_id,id),
    FOREIGN KEY (lab_id) REFERENCES organisation(id),
    FOREIGN KEY (org_id,consent_id) REFERENCES consent(org_id,id)
);
COMMENT ON TABLE sample IS 'Farmer soil or water test request and external lab reference.';
CREATE INDEX ON sample (org_id,field_id);
CREATE INDEX ON sample (lab_id);
CREATE INDEX ON sample (org_id,consent_id);
CREATE TABLE lab_report (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    sample_id uuid NOT NULL,
    version integer NOT NULL CHECK(version>0),
    method label NOT NULL,
    reported_on date NOT NULL,
    document_id uuid NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,sample_id) REFERENCES sample(org_id,id),
    FOREIGN KEY (org_id,document_id) REFERENCES document(org_id,id),
    UNIQUE(sample_id,version)
);
COMMENT ON TABLE lab_report IS 'Versioned signed report returned to the requesting farm.';
CREATE INDEX ON lab_report (org_id,sample_id);
CREATE INDEX ON lab_report (org_id,document_id);
CREATE TABLE measurement (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    lab_report_id uuid NOT NULL,
    metric label NOT NULL,
    value numeric NOT NULL,
    unit label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,lab_report_id) REFERENCES lab_report(org_id,id),
    UNIQUE(lab_report_id,metric)
);
COMMENT ON TABLE measurement IS 'Named measurement with explicit units per laboratory version.';
CREATE INDEX ON measurement (org_id,lab_report_id);
CREATE TABLE snapshot (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    study_id uuid NOT NULL,
    as_of timestamptz NOT NULL,
    method_version label NOT NULL,
    document_id uuid NOT NULL,
    coverage label NOT NULL,
    suppression_floor integer NOT NULL CHECK(suppression_floor>1),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,study_id) REFERENCES study(org_id,id),
    FOREIGN KEY (org_id,document_id) REFERENCES document(org_id,id)
);
COMMENT ON TABLE snapshot IS 'Dated aggregate dataset with reproducible provenance.';
CREATE INDEX ON snapshot (org_id,study_id);
CREATE INDEX ON snapshot (org_id,document_id);
CREATE TABLE market_stat (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    snapshot_id uuid NOT NULL,
    district_id uuid NOT NULL,
    product_id uuid NOT NULL,
    week_start date NOT NULL,
    contributors integer NOT NULL CHECK(contributors>=0),
    requested numeric NOT NULL,
    matched numeric NOT NULL,
    compatible numeric NOT NULL,
    gap numeric GENERATED ALWAYS AS (greatest(0,requested-matched-compatible)) STORED,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,snapshot_id) REFERENCES snapshot(org_id,id),
    FOREIGN KEY (district_id) REFERENCES district(id),
    FOREIGN KEY (product_id) REFERENCES product(id),
    UNIQUE(snapshot_id,district_id,product_id,week_start),CHECK(matched BETWEEN 0 AND requested AND compatible>=0)
);
COMMENT ON TABLE market_stat IS 'Aggregate quantities in product base units for a defined window.';
CREATE INDEX ON market_stat (org_id,snapshot_id);
CREATE INDEX ON market_stat (district_id);
CREATE INDEX ON market_stat (product_id);
CREATE TABLE bulletin (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    snapshot_id uuid NOT NULL,
    language label NOT NULL,
    body label NOT NULL,
    reviewer_id uuid,
    published_at timestamptz,
    expires_at timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,snapshot_id) REFERENCES snapshot(org_id,id),
    FOREIGN KEY (reviewer_id) REFERENCES account(id),
    CHECK(published_at IS NULL OR (reviewer_id IS NOT NULL AND expires_at>published_at))
);
COMMENT ON TABLE bulletin IS 'Reviewed extension or education release with translation and expiry.';
CREATE INDEX ON bulletin (org_id,snapshot_id);
CREATE INDEX ON bulletin (reviewer_id);
CREATE TABLE advice (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    lab_report_id uuid NOT NULL,
    reviewer_id uuid NOT NULL,
    summary label NOT NULL,
    review_on date NOT NULL,
    withdrawn_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,lab_report_id) REFERENCES lab_report(org_id,id),
    FOREIGN KEY (reviewer_id) REFERENCES account(id)
);
COMMENT ON TABLE advice IS 'Individual reviewed field feedback and supersession.';
CREATE INDEX ON advice (org_id,lab_report_id);
CREATE INDEX ON advice (reviewer_id);
CREATE TABLE weather (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    site_id uuid NOT NULL,
    source label NOT NULL,
    observed_at timestamptz NOT NULL,
    metric label NOT NULL,
    value numeric NOT NULL,
    unit label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,site_id) REFERENCES site(org_id,id)
);
COMMENT ON TABLE weather IS 'Dated site observation or forecast with named source.';
CREATE INDEX ON weather (org_id,site_id);
CREATE TABLE prediction (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    site_id uuid NOT NULL,
    model_version label NOT NULL,
    purpose label NOT NULL,
    input_ref label NOT NULL,
    result jsonb NOT NULL,
    reviewer_id uuid,
    expires_at timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,site_id) REFERENCES site(org_id,id),
    FOREIGN KEY (reviewer_id) REFERENCES account(id)
);
COMMENT ON TABLE prediction IS 'Model output pending review. Never grants authority to transact.';
CREATE INDEX ON prediction (org_id,site_id);
CREATE INDEX ON prediction (reviewer_id);

-- Services and logistics
CREATE TABLE resource (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    site_id uuid NOT NULL,
    kind label NOT NULL,
    name label NOT NULL,
    rate_minor money_minor NOT NULL,
    rate_unit label NOT NULL,
    capacity qty,
    capacity_unit text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,site_id) REFERENCES site(org_id,id)
);
COMMENT ON TABLE resource IS 'Equipment, warehouse, processing service or vehicle.';
CREATE INDEX ON resource (org_id,site_id);
CREATE TABLE booking (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    resource_id uuid NOT NULL,
    customer_id uuid NOT NULL,
    starts_at timestamptz NOT NULL,
    ends_at timestamptz NOT NULL,
    state label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,resource_id) REFERENCES resource(org_id,id),
    FOREIGN KEY (customer_id) REFERENCES organisation(id),
    CHECK(ends_at>starts_at)
);
COMMENT ON TABLE booking IS 'Time window reserved at a resource provider.';
CREATE INDEX ON booking (org_id,resource_id);
CREATE INDEX ON booking (customer_id);
CREATE TABLE shipment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    sale_id uuid NOT NULL,
    carrier_id uuid NOT NULL,
    tracking_ref text,
    dispatched_at timestamptz,
    delivered_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,sale_id) REFERENCES sale(org_id,id),
    FOREIGN KEY (carrier_id) REFERENCES organisation(id),
    CHECK(delivered_at>=dispatched_at)
);
COMMENT ON TABLE shipment IS 'Delivery reference for a seller order, shared only by approval.';
CREATE INDEX ON shipment (org_id,sale_id);
CREATE INDEX ON shipment (carrier_id);
CREATE TABLE lot_link (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    input_id uuid NOT NULL,
    output_id uuid NOT NULL,
    input_qty qty NOT NULL,
    output_qty qty NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,input_id) REFERENCES lot(org_id,id),
    FOREIGN KEY (org_id,output_id) REFERENCES lot(org_id,id),
    CHECK(input_id<>output_id),UNIQUE(input_id,output_id)
);
COMMENT ON TABLE lot_link IS 'Input-to-output trace for grading, repacking and processing.';
CREATE INDEX ON lot_link (org_id,input_id);
CREATE INDEX ON lot_link (org_id,output_id);
CREATE TABLE cooperative_member (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    member_org_id uuid NOT NULL,
    joined date NOT NULL,
    ended date,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (member_org_id) REFERENCES organisation(id),
    CHECK(org_id<>member_org_id AND ended>=joined)
);
COMMENT ON TABLE cooperative_member IS 'Organisation-to-organisation cooperative membership.';
CREATE INDEX ON cooperative_member (member_org_id);
CREATE TABLE land_offer (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    field_id uuid NOT NULL,
    terms label NOT NULL,
    document_id uuid NOT NULL,
    expires_at timestamptz NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,field_id) REFERENCES field(org_id,id),
    FOREIGN KEY (org_id,document_id) REFERENCES document(org_id,id)
);
COMMENT ON TABLE land_offer IS 'Proposed lease or collaboration pending land rights review.';
CREATE INDEX ON land_offer (org_id,field_id);
CREATE INDEX ON land_offer (org_id,document_id);

-- Financial records
CREATE TABLE payment (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    sale_id uuid NOT NULL,
    merchant label NOT NULL,
    provider label NOT NULL,
    external_ref text,
    attempt_key uuid NOT NULL UNIQUE,
    amount_minor money_minor NOT NULL,
    currency char(3) NOT NULL,
    state label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,sale_id) REFERENCES sale(org_id,id),
    UNIQUE(provider,merchant,external_ref)
);
COMMENT ON TABLE payment IS 'Merchant-side payment attempt with idempotent request key.';
CREATE INDEX ON payment (org_id,sale_id);
CREATE TABLE payment_event (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    payment_id uuid NOT NULL,
    provider_event label NOT NULL,
    verified_at timestamptz NOT NULL,
    digest label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,payment_id) REFERENCES payment(org_id,id),
    UNIQUE(payment_id,provider_event)
);
COMMENT ON TABLE payment_event IS 'Verified notification metadata, never raw card credentials.';
CREATE INDEX ON payment_event (org_id,payment_id);
CREATE TABLE refund (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    payment_id uuid NOT NULL,
    amount_minor money_minor NOT NULL CHECK(amount_minor>0),
    state label NOT NULL,
    request_key uuid NOT NULL UNIQUE,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,payment_id) REFERENCES payment(org_id,id)
);
COMMENT ON TABLE refund IS 'Refund request tracked separately from settlement.';
CREATE INDEX ON refund (org_id,payment_id);
CREATE TABLE reconciliation (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    payment_id uuid NOT NULL,
    statement_ref label NOT NULL,
    variance_minor bigint NOT NULL,
    reviewed_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,payment_id) REFERENCES payment(org_id,id),
    UNIQUE(payment_id,statement_ref)
);
COMMENT ON TABLE reconciliation IS 'Provider statement comparison and reviewer outcome.';
CREATE INDEX ON reconciliation (org_id,payment_id);
CREATE TABLE cash_entry (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    farm_id uuid NOT NULL,
    season_id uuid,
    sale_id uuid,
    category label NOT NULL,
    day date NOT NULL,
    signed_minor bigint NOT NULL CHECK(signed_minor<>0),
    currency char(3) NOT NULL,
    source_key uuid NOT NULL UNIQUE,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,farm_id) REFERENCES farm(org_id,id),
    FOREIGN KEY (org_id,season_id) REFERENCES season(org_id,id),
    FOREIGN KEY (org_id,sale_id) REFERENCES sale(org_id,id)
);
COMMENT ON TABLE cash_entry IS 'Farm cost or income for operational reporting.';
CREATE INDEX ON cash_entry (org_id,farm_id);
CREATE INDEX ON cash_entry (org_id,season_id);
CREATE INDEX ON cash_entry (org_id,sale_id);
CREATE TABLE finance_request (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    consent_id uuid NOT NULL,
    kind label NOT NULL,
    partner_ref label NOT NULL,
    submitted_at timestamptz,
    state label NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,consent_id) REFERENCES consent(org_id,id)
);
COMMENT ON TABLE finance_request IS 'Consent-bound loan or insurance referral to an external partner.';
CREATE INDEX ON finance_request (org_id,consent_id);

-- Operations
CREATE TABLE device (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    account_id uuid NOT NULL,
    device_key uuid NOT NULL UNIQUE,
    cursor_token text,
    revoked_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (account_id) REFERENCES account(id)
);
COMMENT ON TABLE device IS 'Registered offline device and last accepted cursor.';
CREATE INDEX ON device (account_id);
CREATE TABLE sync_request (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    device_id uuid NOT NULL,
    request_key uuid NOT NULL,
    digest label NOT NULL,
    status label NOT NULL,
    result_ref text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (org_id,device_id) REFERENCES device(org_id,id),
    UNIQUE(org_id,request_key)
);
COMMENT ON TABLE sync_request IS 'Replay key and result for each submitted device mutation.';
CREATE INDEX ON sync_request (org_id,device_id);
CREATE TABLE outbox (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    topic label NOT NULL,
    aggregate_id uuid NOT NULL,
    payload jsonb NOT NULL,
    attempts integer NOT NULL DEFAULT 0,
    next_attempt timestamptz NOT NULL DEFAULT now(),
    sent_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id)
);
COMMENT ON TABLE outbox IS 'Durable queue of integration events written in the business transaction.';
CREATE INDEX ON outbox(next_attempt) WHERE sent_at IS NULL;
CREATE TABLE notification (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    account_id uuid NOT NULL,
    outbox_id uuid NOT NULL,
    channel label NOT NULL,
    language label NOT NULL,
    delivered_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (account_id) REFERENCES account(id),
    FOREIGN KEY (org_id,outbox_id) REFERENCES outbox(org_id,id),
    UNIQUE(account_id,outbox_id,channel)
);
COMMENT ON TABLE notification IS 'Contact delivery status and message language.';
CREATE INDEX ON notification (account_id);
CREATE INDEX ON notification (org_id,outbox_id);
CREATE TABLE audit_log (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    account_id uuid,
    action label NOT NULL,
    entity label NOT NULL,
    record_id uuid NOT NULL,
    reason text,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (account_id) REFERENCES account(id)
);
COMMENT ON TABLE audit_log IS 'Actor and opaque record reference without sensitive record payloads.';
CREATE INDEX ON audit_log (account_id);
CREATE TABLE support_case (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    org_id uuid NOT NULL REFERENCES organisation(id),
    opened_by uuid NOT NULL,
    summary label NOT NULL,
    access_until timestamptz,
    closed_at timestamptz,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE(org_id,id),
    FOREIGN KEY (opened_by) REFERENCES account(id)
);
COMMENT ON TABLE support_case IS 'Support ticket with optional time-limited access approval.';
CREATE INDEX ON support_case (opened_by);
-- Session settings are supplied by trusted middleware, never by end users.
CREATE FUNCTION actor() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('app.actor_id',true),'')::uuid$$;
CREATE FUNCTION current_org() RETURNS uuid LANGUAGE sql STABLE AS $$SELECT nullif(current_setting('app.org_id',true),'')::uuid$$;
CREATE FUNCTION allowed(roles text[]) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT EXISTS(SELECT FROM membership m JOIN account a ON a.id=m.account_id JOIN organisation o ON o.id=m.org_id
 WHERE m.org_id=current_org() AND a.id=actor() AND a.enabled AND o.active AND m.revoked_at IS NULL AND (roles IS NULL OR m.role_code=ANY(roles)))$$;
CREATE FUNCTION record_change() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 INSERT INTO audit_log(org_id,account_id,action,entity,record_id) VALUES(coalesce(NEW.org_id,OLD.org_id),actor(),TG_OP,TG_TABLE_NAME,coalesce(NEW.id,OLD.id)); RETURN NULL;
END$$;
CREATE FUNCTION immutable_event() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'append-only history'; END$$;
CREATE TRIGGER no_rewrite BEFORE UPDATE OR DELETE ON stock_event FOR EACH ROW EXECUTE FUNCTION immutable_event();
CREATE TRIGGER no_rewrite BEFORE UPDATE OR DELETE ON audit_log FOR EACH ROW EXECUTE FUNCTION immutable_event();
CREATE TRIGGER no_rewrite BEFORE UPDATE OR DELETE ON sale_line FOR EACH ROW EXECUTE FUNCTION immutable_event();
CREATE FUNCTION reserved(k uuid) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT coalesce(sum(l.units),0) FROM sale_line l JOIN sale s ON s.id=l.sale_id
 WHERE l.lot_id=k AND (s.state IN ('confirmed','disputed') OR (s.state='held' AND s.hold_until>statement_timestamp()))$$;
CREATE FUNCTION free_units(k uuid) RETURNS numeric LANGUAGE sql STABLE SET search_path=pg_catalog,ifarm,pg_temp AS $$
 SELECT coalesce(sum(delta),0)-reserved(k) FROM stock_event WHERE lot_id=k$$;
CREATE FUNCTION validate_stock() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 UPDATE lot SET revision=revision+1 WHERE id=NEW.lot_id AND org_id=NEW.org_id;
 IF NOT FOUND OR free_units(NEW.lot_id)+NEW.delta<0 THEN RAISE EXCEPTION 'insufficient free stock'; END IF;
 IF NEW.delta<>trunc(NEW.delta) AND EXISTS(SELECT FROM lot l JOIN product p ON p.id=l.product_id WHERE l.id=NEW.lot_id AND p.base_unit='each') THEN RAISE EXCEPTION 'whole units only'; END IF;
 RETURN NEW;
END$$;
CREATE TRIGGER check_stock BEFORE INSERT ON stock_event FOR EACH ROW EXECUTE FUNCTION validate_stock();
CREATE FUNCTION post_stock(k uuid,req uuid,why text,amount numeric,at_time timestamptz) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE prev stock_event;
BEGIN
 IF NOT allowed(ARRAY['owner','manager']) OR why NOT IN ('opening','production','loss','direct_sale','use') THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,1));
 SELECT * INTO prev FROM stock_event WHERE event_key=req AND org_id=current_org();
 IF FOUND THEN
 IF (prev.lot_id,prev.kind,prev.delta,prev.occurred_at,prev.actor_id) IS DISTINCT FROM (k,why,amount,at_time,actor()) THEN RAISE EXCEPTION 'key conflict'; END IF;
 RETURN prev.id; END IF;
 INSERT INTO stock_event(org_id,lot_id,event_key,actor_id,kind,delta,occurred_at) VALUES(current_org(),k,req,actor(),why,amount,at_time) RETURNING id INTO prev.id;
 RETURN prev.id;
END$$;
CREATE VIEW available AS
 SELECT f.*,l.product_id,p.area_name,p.centre,floor(least(free_units(l.id),f.cap_units-reserved(l.id))/f.pack_size) packs
 FROM offer f JOIN lot l ON f.lot_id=l.id JOIN pickup p ON p.id=f.pickup_id JOIN organisation o ON o.id=f.org_id
 WHERE o.active AND f.active AND f.valid_until>statement_timestamp() AND l.status='released' AND (l.expires_at IS NULL OR l.expires_at>statement_timestamp())
 AND NOT EXISTS(SELECT FROM restriction r WHERE r.lot_id=l.id AND r.cleared_at IS NULL);
CREATE FUNCTION nearby(code_in text,lon float8,lat float8,radius_m integer,wanted integer)
 RETURNS TABLE(offer_id uuid,area text,km numeric,available_packs numeric,pack_name text,pack_size numeric,price_minor bigint,currency char(3))
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,ifarm,public,pg_temp AS $$
 SELECT a.id,a.area_name::text,round((ST_Distance(a.centre,q.pt)/1000)::numeric,1),a.packs,a.pack_name::text,a.pack_size::numeric,a.price_minor::bigint,a.currency
 FROM available a JOIN product p ON p.id=a.product_id CROSS JOIN (SELECT ST_SetSRID(ST_MakePoint(lon,lat),4326)::geography pt) q
 WHERE p.code=code_in AND wanted>0 AND radius_m BETWEEN 1 AND 300000 AND a.packs>=wanted AND ST_DWithin(a.centre,q.pt,radius_m) ORDER BY 3,1 LIMIT 100$$;
CREATE FUNCTION hold_offer(k uuid,n integer,expected bigint,pack numeric,req uuid,cart uuid) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE a available; s sale; lid uuid;
BEGIN
 IF NOT allowed(ARRAY['owner','manager','buyer']) OR n<=0 THEN RAISE EXCEPTION 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(req::text,2));
 SELECT * INTO s FROM sale WHERE buyer_id=current_org() AND request_key=req;
 IF FOUND THEN
 IF s.checkout_id IS DISTINCT FROM cart OR NOT EXISTS(SELECT FROM sale_line WHERE sale_id=s.id AND offer_id=k AND packs=n AND price_minor=expected AND pack_size=pack) THEN RAISE EXCEPTION 'key conflict'; END IF;
 RETURN s.id; END IF;
 SELECT lot_id INTO lid FROM offer WHERE id=k FOR UPDATE;
 PERFORM FROM lot WHERE id=lid FOR UPDATE;
 SELECT * INTO a FROM available WHERE id=k AND packs>=n AND price_minor=expected AND pack_size=pack AND org_id<>current_org();
 IF NOT FOUND THEN RAISE EXCEPTION 'offer unavailable'; END IF;
 INSERT INTO sale(org_id,buyer_id,checkout_id,request_key,currency,state,hold_until)
 VALUES(a.org_id,current_org(),cart,req,a.currency,'held',least(clock_timestamp()+interval '15 minutes',a.valid_until)) RETURNING * INTO s;
 INSERT INTO sale_line(org_id,sale_id,lot_id,offer_id,packs,pack_size,price_minor) VALUES(s.org_id,s.id,lid,k,n,pack,a.price_minor);
 INSERT INTO outbox(org_id,topic,aggregate_id,payload) VALUES(s.org_id,'hold.created',s.id,'{}');
 RETURN s.id;
END$$;
CREATE FUNCTION advance_sale(k uuid,action text) RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE s sale; ln sale_line;
BEGIN
 SELECT * INTO s FROM sale WHERE id=k AND org_id=current_org() FOR UPDATE;
 IF NOT FOUND OR NOT allowed(ARRAY['owner','manager']) THEN RAISE EXCEPTION 'denied'; END IF;
 IF s.state=action THEN RETURN action; END IF;
 IF NOT ((s.state='held' AND action IN ('confirmed','cancelled')) OR (s.state='confirmed' AND action IN ('collected','cancelled','disputed'))) THEN RAISE EXCEPTION 'invalid transition'; END IF;
 FOR ln IN SELECT * FROM sale_line WHERE sale_id=k ORDER BY lot_id LOOP
 PERFORM FROM offer WHERE id=ln.offer_id FOR UPDATE;
 PERFORM FROM lot WHERE id=ln.lot_id FOR UPDATE;
 IF action IN ('confirmed','collected') AND (NOT EXISTS(SELECT FROM lot WHERE id=ln.lot_id AND status='released' AND (expires_at IS NULL OR expires_at>clock_timestamp())) OR EXISTS(SELECT FROM restriction WHERE lot_id=ln.lot_id AND cleared_at IS NULL)) THEN RAISE EXCEPTION 'blocked lot'; END IF;
 END LOOP;
 IF s.state='held' AND s.hold_until<=clock_timestamp() THEN action:='expired'; END IF;
 UPDATE sale SET state=action,collected_at=CASE WHEN action='collected' THEN clock_timestamp() END WHERE id=k;
 IF action='collected' THEN
 FOR ln IN SELECT * FROM sale_line WHERE sale_id=k LOOP
 INSERT INTO stock_event(org_id,actor_id,lot_id,event_key,kind,delta,occurred_at) VALUES(s.org_id,actor(),ln.lot_id,ln.id,'collection',-ln.units,clock_timestamp());
 UPDATE offer SET cap_units=CASE WHEN cap_units>ln.units THEN cap_units-ln.units ELSE NULL END,active=active AND (cap_units IS NULL OR cap_units>ln.units) WHERE id=ln.offer_id;
 END LOOP;
 INSERT INTO receipt(org_id,sale_id,confirmed_by,receipt_no) VALUES(s.org_id,k,actor(),k::text);
 END IF;
 INSERT INTO outbox(org_id,topic,aggregate_id,payload) VALUES(s.org_id,'sale.'||action,k,'{}');
 RETURN action;
END$$;
CREATE FUNCTION lock_lot() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF TG_OP='UPDATE' AND (OLD.lot_id<>NEW.lot_id OR (OLD.permanent AND NOT NEW.permanent)) THEN RAISE EXCEPTION 'restriction cannot move or lose permanence'; END IF;
 PERFORM FROM lot WHERE id=NEW.lot_id FOR UPDATE; RETURN NEW;
END$$;
CREATE TRIGGER restriction_lock BEFORE INSERT OR UPDATE ON restriction FOR EACH ROW EXECUTE FUNCTION lock_lot();
CREATE TRIGGER keep_block BEFORE DELETE ON restriction FOR EACH ROW EXECUTE FUNCTION immutable_event();
CREATE FUNCTION complete_transfer(k uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,ifarm,pg_temp AS $$
DECLARE tr transfer; moment timestamptz;
BEGIN
 SELECT * INTO STRICT tr FROM transfer WHERE id=k FOR UPDATE;
 IF tr.completed_at IS NOT NULL THEN RETURN; END IF;
 PERFORM FROM animal WHERE id=tr.animal_id AND ended_on IS NULL FOR UPDATE;
 IF NOT FOUND OR num_nonnulls(tr.seller_confirmed,tr.buyer_confirmed,tr.reviewer_id,tr.clearance_ref,tr.settlement_ref)<5 OR EXISTS(SELECT FROM animal_flag WHERE animal_id=tr.animal_id AND closed_at IS NULL) THEN RAISE EXCEPTION 'blocked transfer'; END IF;
 moment:=clock_timestamp();
 UPDATE ownership SET ends_at=moment WHERE animal_id=tr.animal_id AND owner_id=tr.seller_id AND ends_at IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'wrong owner'; END IF;
 INSERT INTO ownership(animal_id,owner_id,starts_at,proof_ref) VALUES(tr.animal_id,tr.buyer_id,moment,k::text);
 UPDATE transfer SET completed_at=moment WHERE id=k;
 UPDATE animal_listing SET closed_at=moment WHERE animal_id=tr.animal_id AND closed_at IS NULL;
END$$;
-- Only an approved research worker should read this projection.
CREATE VIEW active_participant AS
SELECT e.study_id,e.participant_code,c.org_id AS source_org,s.org_id AS researcher_org
FROM enrolment e JOIN study s ON s.id=e.study_id JOIN consent c ON c.id=e.consent_id
WHERE c.recipient_id=s.org_id AND c.purpose='research:'||s.id::text AND c.revoked_at IS NULL AND c.expires_at>statement_timestamp();
CREATE VIEW reportable_market AS
SELECT m.* FROM market_stat m JOIN snapshot s ON s.id=m.snapshot_id AND s.org_id=m.org_id
WHERE m.contributors>=s.suppression_floor;
CREATE VIEW active_referral AS
SELECT r.id,r.health_case_id,r.professional_id,h.org_id AS farm_org,p.org_id AS provider_org
FROM referral r JOIN professional p ON p.id=r.professional_id JOIN health_case h ON h.id=r.health_case_id JOIN consent c ON c.id=r.consent_id
WHERE c.org_id=h.org_id AND c.recipient_id=p.org_id AND c.purpose='case:'||h.id::text
AND c.revoked_at IS NULL AND c.expires_at>statement_timestamp() AND r.expires_at>statement_timestamp() AND r.withdrawn_at IS NULL
AND p.verified_by IS NOT NULL AND p.valid_to>=current_date AND h.closed_at IS NULL;
CREATE FUNCTION guard_lot_source() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,ifarm,pg_temp AS $$
BEGIN
 IF NEW.harvest_id IS NOT NULL AND NOT EXISTS(SELECT FROM harvest h JOIN season s ON s.id=h.season_id JOIN field f ON f.id=s.field_id WHERE h.id=NEW.harvest_id AND s.product_id=NEW.product_id AND f.site_id=NEW.site_id) THEN RAISE EXCEPTION 'harvest mismatch'; END IF;
 IF NEW.flock_id IS NOT NULL AND NOT EXISTS(SELECT FROM flock WHERE id=NEW.flock_id AND site_id=NEW.site_id) THEN RAISE EXCEPTION 'flock mismatch'; END IF;
 RETURN NEW;
END$$;
CREATE TRIGGER lot_source BEFORE INSERT OR UPDATE OF site_id,harvest_id,product_id,flock_id ON lot FOR EACH ROW EXECUTE FUNCTION guard_lot_source();

ALTER TABLE membership ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON membership FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON membership FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE document ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON document FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON document FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE consent ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON consent FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON consent FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE farm ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON farm FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON farm FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE site ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON site FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON site FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE site_assignment ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON site_assignment FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE pickup ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON pickup FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON pickup FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE field ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON field FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON field FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE season ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON season FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON season FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE forecast ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON forecast FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON forecast FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE field_activity ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON field_activity FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE harvest ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON harvest FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON harvest FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE flock ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON flock FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON flock FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE flock_day ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON flock_day FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON flock_day FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE lot ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON lot FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON lot FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE stock_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON stock_event FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON stock_event FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE restriction ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON restriction FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON restriction FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE offer ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON offer FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON offer FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE demand ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON demand FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE sale ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON sale FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON sale FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE sale_line ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON sale_line FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON sale_line FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE receipt ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON receipt FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON receipt FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE dispute ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON dispute FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE professional ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON professional FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON professional FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE clinic_slot ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON clinic_slot FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE health_case ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON health_case FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON health_case FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE appointment ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON appointment FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE care_plan ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON care_plan FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE supply_batch ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON supply_batch FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE treatment ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON treatment FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON treatment FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE treatment_block ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON treatment_block FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE study ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON study FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE sample ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON sample FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON sample FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE lab_report ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON lab_report FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE measurement ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON measurement FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE snapshot ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON snapshot FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON snapshot FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE market_stat ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON market_stat FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE bulletin ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON bulletin FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON bulletin FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE advice ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON advice FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE weather ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON weather FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE prediction ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON prediction FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE resource ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON resource FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE booking ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON booking FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE shipment ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON shipment FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE lot_link ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON lot_link FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE cooperative_member ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON cooperative_member FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE land_offer ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON land_offer FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE payment ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON payment FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON payment FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE payment_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON payment_event FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE refund ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON refund FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE reconciliation ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON reconciliation FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE cash_entry ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON cash_entry FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON cash_entry FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE finance_request ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON finance_request FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE device ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON device FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE sync_request ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON sync_request FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE outbox ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON outbox FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
CREATE TRIGGER log_change AFTER INSERT OR UPDATE OR DELETE ON outbox FOR EACH ROW EXECUTE FUNCTION record_change();
ALTER TABLE notification ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON notification FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON audit_log FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
ALTER TABLE support_case ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_read ON support_case FOR SELECT USING (org_id=ifarm.current_org() AND ifarm.allowed(NULL));
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ifarm FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA ifarm FROM PUBLIC;
COMMIT;
