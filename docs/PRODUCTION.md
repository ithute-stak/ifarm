# Phase 4 · Production pilot

Use the web workspace with synthetic data. Apply Alembic 005 after 004. The migration preserves older flocks that lack a reliable opening count and excludes them from daily entry until reviewed. It does not convert existing stock to production records.

## Poultry walkthrough

1. Under Farm, register a farm and its pickup location. Under Production choose the site. A manager or owner can register a flock, for example 100 birds and 80 laying hens. Cattle produce milk in litres and sheep produce wool in kilograms.
2. A worker assigned to the site can choose a group and submit a daily entry. Enter days in ascending order. Save one daily total per group. Closing animals equal the preceding count plus additions less departures and deaths. Record closing layers, gross eggs, rejected eggs and feed consumed in kg.
3. For 93 eggs and three rejections, inventory receives 90 eggs in one pending lot. A zero-output day still updates the headcount and feed history. Entering all rejected units creates no lot.
4. A manager or owner reviews the entry and confirms eligibility. In Production history choose Review and offer for sale. A tray of 30 at 6000 lisente offers three trays at M60 each. Offer dates use the device time zone. A restriction blocks publication. There is no automatic health or veterinary clearance.
5. Use Farm to see remaining units, reservations and offered packs. The manual stock form cannot add further production to a measured lot. Record each new day separately. Do not enter the same physical output on a separate manual lot.

## Crops and cash

Use Land to plan a crop on an existing field or Crops to register an estimated field and planting. A forecast is not inventory. Select the season and record each graded harvest batch under Production. Enter a unique batch name per season, date, grade, gross amount and rejected amount. Use whole heads for cabbage and kg for maize. Multiple batches can belong to one harvest day.

The dashboard defaults to 30 days and supports up to 366 days, inclusive, in Africa/Maseru dates. Groups show current headcounts. Totals cover the selected dates and are separated by product. History lists the latest 100 production entries. Managers can record LSL income and expenses in lisente. The summary shows net recorded cash for the farm, with the latest 30 cash entries. It does not infer payment from an order, calculate accrual profit, depreciate equipment or reconcile bank transactions.

## Boundaries

- The API checks site and organisation scope. Owners and managers can register groups, submit daily production, harvest, record cash and publish. Site workers can submit daily records and view assigned animal output. Buyer workspaces cannot access production reports.
- Each command takes a stable request_id UUID. Replay an identical request with that ID after a lost response. The database serialises concurrent retries and returns the original result. Other payloads reusing the ID fail. Browser retries preserve the ID for the unchanged form while mounted. After reload check history before resubmitting, especially for cash.
- POST /v1/production accepts group, daily, harvest, cash and publish actions. GET /v1/production/sites lists eligible sites. POST /v1/production/report takes site, start and end. See [OpenAPI](openapi.json).
- Data entry is append-only in the pilot. There is no backdating behind a recorded day or self-service reversal. Before using real data add a reviewed correction process, independent delivery and treatment checks, reconciliation of physical stock, mobile offline capture and full accounting. The native Flutter client only prevents manual additions on measured lots. Use the web dashboard for this phase.
