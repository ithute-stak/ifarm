# API pilot / version 1

Use the interactive local reference at http://127.0.0.1:8000/docs. The static [OpenAPI contract](openapi.json) can also be imported by a client. Health, API documentation, registration, login and recovery are public. Use an Authorization bearer header with a session token for the remaining routes. Do not place passes in URLs or logs.

| Request | User and result |
|---|---|
| GET /health | Database connectivity and product read check |
| GET /v1/workspace | Signed-in organisation, manager-only sites and balances, product catalogue, districts, recent orders |
| POST /v1/farms | Manager adds a farm, private site and separate pickup point atomically |
| POST /v1/lots | Manager publishes a zero-balance lot with price in lisente, pack units and cutoff |
| POST /v1/lots/{lot}/events | Manager submits a positive quantity and movement type. The API sets the sign |
| POST /v1/forecasts | Manager creates a new field, season and expected amount. This never increases stock |
| POST /v1/search | Nearby matches in approximate distance order. Longitude and latitude belong in the request body |
| POST /v1/holds | Buyer reserves a single offer for up to 15 minutes at the expected pack size and price |
| POST /v1/orders/{order}/{state} | Seller confirms, cancels, disputes or completes a pickup. Only legal transitions succeed |

## Example near Maputsoe

Send this body to POST /v1/search.

```json
{"product":"EGG","lon":27.9,"lat":-28.9,"metres":20000,"packs":15}
```

Read the offer ID, size and price from the selected result. A 30-egg pack priced at 6000 lisente costs M60. Submit the returned value as size, along with offer, price_minor, packs, a new request_id UUID and a checkout UUID. The database rechecks availability. The manager confirms the returned order ID, then records collection. The buyer refreshes workspace to see the result.

## Retries

For uncertain stock or hold submissions reuse the entire original payload, including request_id and timestamp or checkout. If receipt is uncertain in the browser, refresh first and inspect orders and stock. The pilot web interface does not persist an offline queue. Never send a new request key until the outcome is known. An invalid or expired pass returns 401. A denied operation can return 403. On 409 recheck stock, ownership or existing submissions. Correct invalid input on 422. If unavailable, preserve pending work and retry safely.

## Account endpoints

All commands below accept POST. Consult the generated OpenAPI schema for field types. Treat response tokens, recovery codes and invitation codes as secrets. Never log them.

| Path | Behaviour |
|---|---|
| /v1/auth/register | Create a personal identity and new farmer or buyer workspace, return a token and one recovery code |
| /v1/auth/login | Sign in to the home workspace |
| /v1/auth/logout | Revoke this session. Set the everywhere query parameter to true on the API for all sessions |
| /v1/auth/password | Verify the old password, replace credentials, revoke sessions and issue a new recovery code |
| /v1/auth/recover | Consume the saved recovery code, replace credentials and require a new sign-in |
| /v1/account/profile | Update display name and language preference |
| /v1/account/switch | Select an active organisation membership for this session |
| /v1/team/invite | Create a recipient-bound invitation for a manager or site worker |
| /v1/team/accept | Redeem once. Reload workspace and switch explicitly |
| /v1/team/invite/{id}/remove | Cancel a pending invitation |
| /v1/team/member/{id}/remove | Revoke a staff membership using its membership ID |

GET /v1/workspace includes a profile for registered users. Demo accounts have a null profile. See [Accounts](ACCOUNTS.md).

See [Land](LAND.md) for private GPS boundaries, field activities, seasonal planning and evidence endpoints.

See [Production](PRODUCTION.md) for production actions, request keys, pending inventory and aggregate reports.

## Livestock

- GET /v1/livestock returns workspace animals, market offers and participating transfers.
- GET /v1/livestock/{animal} returns an owned passport and base64 PNG QR plus optional JPEG thumbnail.
- POST /v1/livestock takes a UUID request_id and an action. Reuse the same key and payload for a retry. Supported actions are register, tag, photo, weight, breeding, flag, list, buy, bid, withdraw, close, confirm and cancel. The result includes animal, number and the related id when applicable. Use integer lisente, ISO dates and a time zone offset for auction deadlines.

See [Livestock](LIVESTOCK.md) for access and manual review. Completion has no HTTP endpoint.

## Animal health

- GET /v1/health returns today in Lesotho, applications, verified providers, owned animals, referring cases, the assigned provider inbox and passport health records. The public GET /health remains a service readiness check.
- POST /v1/health accepts apply, refer, withdraw or review with a fresh UUID request_id. Retry an unchanged command with its original key. The response id identifies the application or referral. See OpenAPI for each payload. Only the selected verified account can review a currently shared case.

See [Animal health](HEALTH.md) for credential approval and privacy boundaries.

## Clinic pharmacy

GET /v1/pharmacy returns enabled=false for an owner or buyer without a verified provider credential. Verified providers see their clinic catalogue, batches, active authorisations and dispensing history. POST /v1/pharmacy accepts receive, quarantine, authorise, cancel or dispense. Supply a new UUID request_id per command and reuse it only for an identical retry. See [Clinic pharmacy](PHARMACY.md) for dispensing and hold semantics.

## Insights

GET /v1/insights returns the current workspace's weekly production, outlook, crop plans, reviewed district totals and participation state. Registered owners and managers only. POST /v1/insights/consent accepts a strict boolean opt_in and the latest integer revision. Only owners can change it. After a conflict refresh before deciding again. See [Research Information Tank](INSIGHTS.md) for the methodology and review process.

## Soil laboratory

GET /v1/labs returns the current owner's fields, directory and requests or an assigned provider's permitted cases. POST /v1/labs supports request, collect, receive, report, advise and withdraw. Use a new UUID request_id for each operation and preserve it on an unchanged retry. Provide the selected field revision for a request and the latest report version for submissions. See [Soil pilot](LABS.md) and the OpenAPI schema.

## Cooperatives

GET /v1/cooperatives returns the directory, the current account's eligible offers and applications, shared market, member purchasing rounds and buyer reservations. POST /v1/cooperatives accepts create, apply, accept, decline, leave, share, unshare, open, pledge, close and checkout. Reuse request_id only for an identical retry. Each checkout line supplies the offer UUID, pack count, price in lisente and pack size. The response contains the shared checkout id and individual order IDs. See [Cooperatives](COOPERATIVES.md) for the walkthrough.

## Transport and equipment hire

GET /v1/logistics returns public listings and reserved windows, eligible confirmed purchases and participating bookings. POST /v1/logistics takes a fresh UUID request_id and one of list, unlist, book, accept, cancel, start, return or finish. Keep the same key and payload for retries. Send timestamps with offsets, hourly price in lisente and a sale UUID and destination district for transport. The result id identifies a resource or booking. See [Logistics](LOGISTICS.md).

## Finance pilot

GET /v1/finance returns scoped partner options, requests, reviewer inbox, eligible purchases and local comparison history. POST /v1/finance accepts submit, review, close, withdraw, simulate and reconcile. Monetary inputs are whole lisente. Keep request_id unchanged only for an identical retry. The simulator has no external payment endpoint, credentials or callback handler. See [Finance pilot](FINANCE.md).

## Farm weather

GET /v1/weather returns the Lesotho date and permitted site forecasts, limits, harvest windows and per-account read status. POST /v1/weather accepts manual, limits, seen or refresh with the latest site revision. Refresh requires an activated service and explicit owner consent. A stale edit returns 409. See [Weather](WEATHER.md) for data handling.

## Learning

GET /v1/learning returns lessons, personal progress, eligible advisers, the caller's questions and assigned open questions. POST /v1/learning takes a request_id UUID and one action. Use bookmark (lesson, saved), quiz (lesson, zero-based choice), ask (lesson, adviser UUID, language en or st, message, consent true), answer (ticket UUID, message) or withdraw (ticket UUID). Messages accept 1–500 characters. The result is a ticket UUID for ask, correctness for quiz and true for other successful actions. Retry the same payload with the original UUID. Read again for current access and status.

## Districts

GET /v1/districts returns the last completed Monday (latest), product units, districts, reviewed market and permitted production cells, and the caller's own survey history. Empty cells mean unknown. POST /v1/districts accepts action report with code, district, week (latest Monday), amount in product base units, consent true and, for sellers only, price_minor per unit in lisente. Action withdraw takes report (UUID). Success returns id. After an uncertain response refresh mine before retrying. Each workspace may report once per week and product, including withdrawn entries.

## Farm accounting

GET /v1/accounting returns the current Africa/Maseru month. GET /v1/accounting/2026-12-01 selects December 2026. Use a month’s first day. Both require a registered owner or manager. The response includes farms, product choices and host-owner cooperative summaries. Money is in lisente. Computed perUnit can include fractional lisente.

POST /v1/accounting accepts a request_id UUID, farm UUID and day. Reuse the same UUID and payload when retrying. Action entry takes direction (income or expense), category, positive integer amount and optional product code. Action plan takes the first day of the month, opening, expected receipts in expected, expense limit in budget and revision. Start with revision 0. Refresh after a 409 before making another change. A successful write returns id.

## Workforce

GET /v1/workforce returns the current Africa/Maseru month. GET /v1/workforce/2025-05-01 selects the contract roster, attendance and tasks for May 2025. Managers receive null pay details. Owners also receive the gross preview or issued slip.

POST /v1/workforce accepts a request_id UUID and action. Retry an uncertain submission using the original request_id and identical body. A successful response returns id.

- register uses farm, number, name, job, kind (casual or permanent), day (start), optional end, basis (monthly or hourly), rate and overtime_rate in lisente.
- attendance uses employee, day, regular and overtime in minutes, and the current employee revision. Replaces that day before issue.
- assign uses employee, day (due date) and title. complete uses employee and task.
- issue uses employee, day (month start), revision, gross in lisente and confirmed true. The database recalculates the amount.
- paid uses employee, slip, day (payment date) and confirmed true. It records one expense and does not send money.

Refresh after a conflict. An issued period is locked. See [Workforce](WORKFORCE.md).

## Machinery

GET /v1/machinery returns the local date, permission flag, sites, unlinked equipment and registered assets with totals and recent events. POST /v1/machinery returns id. Send a fresh request_id UUID per action. Retry an uncertain submission with the original UUID and identical payload. Amounts are integer lisente, fuel is millilitres, duration is minutes and dates are local to Africa/Maseru.

- register uses tag, acquisition day, cost, residual, life in months and first service due. Supply either an existing equipment resource UUID or a site UUID and name.
- All other commands take resource and revision. publish takes an hourly price.
- use, service, breakdown and repair take day and note. use takes minutes and fuel. service requires the next due date. A positive paid amount requires confirmed true and is unavailable for breakdowns.
- Refresh after a 409. Use Logistics to unlist equipment after closing open bookings.

## Nearby split orders

POST /v1/nearby/plans takes the same product, packs, lon, lat and metres as /v1/search. It returns an array of complete multi-offer allocations with token, strategy, pack, size, unit, grade, total in lisente and lines. Each line contains offer, area, km, packs and price in lisente per pack. The result can be empty.

POST /v1/nearby/reserve takes those original search fields plus the selected token and a fresh request_id UUID. The server selects a matching current plan and creates all orders in one transaction. Success returns checkout and orders (UUIDs). Retry the identical body after an uncertain outcome. An unavailable plan or reuse with changed input returns 409. The buyer's GET /v1/workspace order rows include pickup details and the shared checkout ID for these reservations. See [Nearby pickups](NEARBY.md).

## Phase 21 pickup planning

Owner workspace map_settings carries pickup IDs, coordinates, publication state and revisions. POST /v1/pickups/visibility accepts pickup, revision and visible. Reload after a 409. Buyer orders include destination only while confirmed and published.

POST /v1/nearby/map takes the nearby search body and returns pins and road_enabled. POST /v1/nearby/trip adds exactly one plan token or offer UUID (field offer), returning (default true), roads and consent (both default false). The path uses latitude then longitude. Stops group offers by coordinate. Distance is in metres and seconds is null for straight lines. On 409 check visibility and repeat search. See [route guidance](ROUTES.md).

## Transport quotes

GET /v1/logistics includes calls visible to the buyer and invited providers. A provider sees only its own bid rows. POST /v1/logistics accepts the following actions with a fresh request_id UUID per intent. Reuse the same payload and key on retry.

| Action | Fields | Result ID |
| --- | --- | --- |
| invite | sale, vehicles (1–20 distinct vehicle UUIDs), district, start, end with timezone | call |
| bid | bid, amount (total lisente) | bid |
| withdraw_bid | bid | bid |
| close_call | call | call |
| award | bid, amount (exact quoted lisente) | accepted booking |

Refresh after a conflict. See [transport quotes](FREIGHT.md) for expiry and dispatch.

### Multiple pickups

The invite action accepts an optional additional_sales array of up to 19 distinct confirmed sale UUIDs after the first sale. The order determines the displayed itinerary. Calls and bookings for combined trips include stops with pickup, product, packs, state, collected_at and a buyer-only sale ID. The top-level packs field covers the whole trip. Use stops for individual product names and pickup areas. Dispatch requires every handover. The web client generates the text receipt from a completed booking. The single-sale request remains compatible.

### Simulated delivery escrow

GET /v1/logistics includes demo.quotes and demo.payments keyed by buyer booking ID, plus demo.shares restricted to the recipient. POST /v1/logistics accepts action demo_hold, request_id, booking and expected (positive integer lisente). No client-supplied recipients or allocations are accepted. Reuse the same key and body on retry. Refresh on 409. The booking transition controls release, refund or review. See [escrow simulation](ESCROW.md).

### Delivery disputes

GET /v1/logistics returns demo.issues scoped to the buyer and eligible reviewers. GET /v1/logistics/evidence/{escrow} returns a private base64 JPEG in photo. POST /v1/logistics uses a request_id UUID per intent.

- report_issue accepts escrow, reason (damage, missing, wrong_product, failed_delivery), details and optional raw base64 photo.
- resolve_issue accepts escrow, reason and booking_state from the current case, decision and lines. Supply every allocation id exactly once with refund in whole lisente. Zero releases a share in full. On conflict refresh the case.

See [the review walkthrough](DISPUTES.md) for permissions, outcomes and limitations.

### Verified reviews

GET /v1/reviews returns eligible transactions and the signed-in workspace's sent and received feedback. POST /v1/reviews takes request_id, kind (farm or carrier), target (sale or booking UUID), stars (integer 1–5), optional note (1–400 characters), and quality (integer 1–5, farm only). Repeat the original payload and request ID for a retry. A second review conflicts.

Search offers, vehicle resources and buyer-visible freight bids include rating. Combined plans carry ratings keyed by offer ID outside the reservation token. A missing score is null. See [reviews](REVIEWS.md) for scope and averaging.

### Notifications

GET /v1/notifications returns unread and items for the authenticated account and workspace. Each item includes an opaque item key, category, destination module, message, optional due date, priority and seen flag. POST /v1/notifications/read accepts an items array of 1–100 keys and returns the updated feed. Repeats are safe. Out-of-scope or stale keys are ignored. See [inbox rules](NOTIFICATIONS.md).

### Market intelligence

GET /v1/market-intelligence returns districts, productionAllowed and products with four weeks ordered oldest first. A week's price is the mean of reviewed district medians in maloti per base unit. Change uses adjacent matched districts only. Coverage and matched count reporting districts. A district balance is wanted minus offered. Missing values are null or omitted. Production fields are omitted for buyers. See [market intelligence](MARKET_INTELLIGENCE.md).

## Production planning

Owners and managers can use these routes within their active workspace.

- `GET /v1/planning` returns eligible sites, product units, recent usable output, reviewed market gaps and up to 50 saved plans.
- `POST /v1/planning/preview` calculates a scenario without saving it. Supply the full period's yield and costs. Monetary inputs and calculated monetary results are integer lisente. Survey prices are in maloti.
- `POST /v1/planning` accepts the same assumptions plus a UUID `request_id`. The server recalculates the snapshot. Reuse the key only for an identical retry.

See [Production planning](PLANNING.md) for units and examples.

## Business plans

Registered owners and managers can call `GET /v1/planning/business-plans` for the latest 50 workspace snapshots. Use `POST /v1/planning/business-plans` with a saved scenario UUID (`scenario`), a new `request_id` UUID, integer `contribution` in lisente, and four required texts of up to 400 characters each (`objective`, `customers`, `spending`, `risks`). The server derives the request from period cost less contribution and captures the site's recent output. Retry the same payload with the same key to retrieve the original snapshot. A changed payload under the same key returns 409.
