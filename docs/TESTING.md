# Repeatable verification

Use an isolated new PostgreSQL 17 cluster with PostGIS 3.5 available. Tests create roles, sample farms and orders. Never use a shared database. Python 3.12, Node 24, psql and a local Chromium browser are used in development.

Set standard PostgreSQL PGUSER, PGPASSWORD, PGHOST, PGPORT and PGDATABASE variables for the fixture administrator. Set MIGRATION_URL to its SQLAlchemy postgresql+psycopg URI. APP_PASSWORD is a fresh local hex password. Set DATABASE_URL for ifarm_api on the same database with APP_PASSWORD. Use only synthetic fixtures.

    python -m pip install -r requirements-test.txt
    python scripts/init.py
    psql -X -v ON_ERROR_STOP=1 -f database/003_test.sql
    python database/race_test.py
    IFARM_DEMO=1 python -m pytest -q
    (cd web && npm ci && npm run build)

The restricted role must pass tests for workspace isolation, event replay, stock competition, scoped history and collection. Database scripts 001 and 002 are embedded in Alembic. 004 is applied by revision 002. Revision 003 installs 005_identity.sql. Do not apply the standalone SQL files again. To check migration state run alembic current.

## Browser journey

Use a separate freshly migrated database with no demo records so only one matching seller is listed. Start uvicorn api.main:app --no-access-log and in web run npm start. Install Playwright for Python and set CHROMIUM_PATH to the local Chromium executable or use Playwright's installed default. Run:

    PYTHONPATH=. IFARM_DEMO=1 python tests/browser_smoke.py

The test signs in two independent users on desktop and narrow layouts. It reserves 15 trays, verifies M900, confirms handover and checks the remaining five trays. It does not collect money.

## Testing limits

Run mobile verification as described in mobile/README.md. Verify the Compose stack on a Docker host before relying on it. No real identity provider, national animal registry, external payments or clinical actions are connected.
For the account and staff browser test, run PYTHONPATH=. IFARM_DEMO=1 python tests/browser_accounts.py with the same servers. It creates two independent synthetic users and a staff invitation.

Revision 004 installs database/006_land.sql. The browser account check now exercises map clicks, field area, soil observations, PDF round trips and narrow layouts. Test the API file directory in disposable storage.

Apply revision 005 for production. tests/test_production.py covers concurrent retries, group counts, harvests, pending stock, access and cash. The Chromium account check includes worker entry, manager release and dashboard totals.

Revision 006 applies database/008_passports.sql. Run tests/test_passports.py against a disposable database with both test URLs configured. It checks tag uniqueness, photo handling, lineage, auction deadlines, simultaneous purchases, reported animals and access before and after review. The account browser test registers a cow, displays a QR and records weight at 375px width.

Revision 007 applies database/009_health.sql. tests/test_health.py covers owner isolation, credential checks, explicit consent, access expiry, withdrawal, transfer, visit replay and private assessments. The account browser test uses MIGRATION_URL to approve a synthetic application and exercises both sides of the referral at phone widths.

Revision 008 applies database/010_pharmacy.sql. tests/test_pharmacy.py covers clinic isolation, stock contention, retry safety, quarantine, expiry, consent withdrawal, cancellation, sale blocks and manual release. The browser journey verifies a two-pack receipt, authorisation and one-pack issue with an owner-visible passport entry.

Revision 009 applies database/011_insights.sql. tests/test_insights.py verifies incomplete weeks, seven-day estimates, crop windows, owner and manager access, small and dominated cohorts, stale choices, independent review, expiry and withdrawal. Chromium exercises the Insights tab and consent controls at 375px.

Revision 010 applies database/012_labs.sql. tests/test_labs.py checks consent, participant isolation, sequence, version races, corrections, expiry and revocation. The Chromium account journey uses three separate sessions and MIGRATION_URL on an isolated test database to enrol two synthetic providers.

Revision 011 applies database/013_cooperatives.sql. tests/test_cooperatives.py exercises requests, permissions, pledges, leaving, split holds, replay, rollback, cross-market competition and incompatible packs. The browser account test covers membership, shared stock, a purchasing round and a reservation at phone widths.

Revision 012 installs database/014_logistics.sql. tests/test_logistics.py checks conflicting acceptances, quoted rates, order ownership, vehicle limits, seller collection, dispatch, cancellation, buyer confirmation and equipment returns. The isolated fixture advances booking windows in PostgreSQL to exercise handovers without a real wait. Each farm test client has a separate synthetic host to keep unrelated registration tests from consuming one IP quota. Account throttling remains enabled. Chromium checks provider and customer layouts at phone widths.

Revision 013 applies database/015_finance.sql. tests/test_finance.py covers loan and insurance enquiries, explicit consent, access boundaries, withdrawal, expiry, concurrent retries, stale amounts, simulated declines and unresolved discrepancies. The phone-width browser journey uses a test reviewer and a collected cooperative order.

Revision 014 installs database/016_weather.sql. tests/test_weather.py covers date bounds, alert thresholds, site isolation, per-account reads, revisions, harvest overlap, stale data and mocked provider responses. The browser test checks owner and worker views. Automated tests neither require nor contact a live forecast service.

Revision 015 installs database/017_learning.sql. tests/test_learning.py checks progress, consent, retry behaviour, question isolation, withdrawal, expiry and competing replies. tests/browser_accounts.py switches languages, bookmarks and completes a lesson and checks the question and reply across two phone-sized sessions.

Revision 016 installs database/018_districts.sql. tests/test_districts.py exercises market roles, reporting windows, quantities, duplicate prevention, small groups, dominance, independent review, withdrawal and frozen cohorts. tests/test_insights.py verifies production visibility across both views. Chromium covers product and district selection, week switching and seller and buyer withdrawal at phone widths.

Revision 017 installs database/019_accounting.sql. tests/test_accounting.py checks shared Production cash entries, period and farm isolation, staff access, concurrent retries, stale plans, unassigned expenses, missing output and collected cooperative orders. The Chromium test enters wages, checks an overrun and switches between months at phone width.

Revision 018 installs database/020_workforce.sql. tests/test_workforce.py verifies time corrections, calendar proration, overtime, role boundaries, period locks, confirmation, replay and two simultaneous wage postings. Chromium checks employee registration, task completion, print isolation, PDF generation and the Accounting expense at phone width.

Revision 019 installs database/021_machinery.sql. tests/test_machinery.py covers asset isolation, valuation limits, usage chronology, service deadlines, concurrent expense retries and rental transitions during breakdowns. The browser test links a booked tractor, records fuel and paid costs, schedules service and checks the renter view before and after repair.

Phase 19 adds no schema migration. tests/browser_accounts.py verifies desktop module search, narrow-screen navigation, worker restrictions, dashboard layout and the route from an empty market search to cooperative offers. tests/test_staging.py renders the Compose overlay with disposable settings when Docker is installed. It starts no services. Run the two browser journeys separately from the Compose configuration check.

Revision 020 installs database/022_nearby.sql. tests/test_nearby.py exercises independent egg suppliers, two competing buyers, stale prices and quantities, grade and pack mismatches, radius boundaries, isolation, shared checkout references and maize price versus distance. The account browser journey seeds two independent sellers in a separate search area, checks the mobile pickup plan and reserves 15 trays for M900.

Revision 021 installs database/023_routes.sql. tests/test_routes.py checks visibility, stale revisions, eligibility, grouping, confirmed destinations and simulated road service requests. tests/browser_accounts.py publishes and hides a pin, plans two stops at phone width, compares a quote with fuel, then checks the confirmed link without opening it.

Revision 022 installs database/024_freight.sql. tests/test_freight.py covers separate provider views, capacity, price checks, replay, competing awards, direct calendar conflicts, sale cancellation and delivery. The browser journey invites a listed vehicle, quotes M50 and checks the awarded booking and reference.

Revision 023 installs database/025_manifests.sql. tests/test_manifests.py covers combined capacity, duplicate and foreign orders, replay, partial pickup, concurrent direct booking and secondary cancellation. Chromium uses a synthetic two-farm checkout, advances its booking window in the isolated database and reads back the downloaded receipt.

Revision 024 installs database/026_escrow.sql. tests/test_escrow.py covers authorization, stale totals, duplicate attempts, isolated recipients, release on delivery, refund, review and exclusion from single-order simulations. Chromium checks the M950 split and delivery transition. No payment service or credentials are used.

Revision 025 installs database/027_disputes.sql. tests/test_disputes.py covers automatic cases, private images, rejection of conflicted reviewers, decision races, full and partial refunds, stale requests and failed delivery. The mobile test checks a M60 refund from a M950 trip with synthetic evidence.

Revision 026 installs database/028_reviews.sql. tests/test_reviews.py covers buyer ownership, score validation, one review under contention, dispute gating, provider privacy and summary fields. Chromium submits feedback after resolving the synthetic two-farm dispute, checks provider isolation and reads the carrier score.

Revision 027 installs database/029_notifications.sql. tests/test_notifications.py covers scoped worker weather, forecast replacement, planting, stock changes, personal read state, veterinary follow-ups and trade visibility. Chromium checks the review notification filter, persistence after refresh and opening Orders.

Phase 28 uses existing schema revision 027. Market intelligence tests cover changing district participation, missing weeks, unit isolation, buyer and worker permissions and withdrawal after publication. Chromium publishes a synthetic five-seller, five-buyer survey in the disposable database and checks price, quantity gap, product selection and phone-width layout.

## Phase 29

Run `python -m pytest tests/test_planning.py` with the database fixture above. The mobile account workflow also calculates a weekly egg plan, checks the downside, saves and reloads the snapshot, reuses the inputs and verifies that changing to maize clears the egg assumptions.

## Phase 30

With migration 029, run `python -m pytest tests/test_business_plans.py`. Check cross-workspace denial, concurrent retries, contribution limits, missing data, and a new daily record after saving. The mobile account test saves a proposal, reloads it, verifies the funding and downside amounts and renders an A4 PDF with the workspace controls hidden.
