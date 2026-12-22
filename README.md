# iFarm • Lesotho

A working local pilot for agricultural production and nearby trade, alongside the Research Information Tank (RIT) database design. **Use synthetic data only. No live payments, veterinary treatment or official animal transfers.**

## Phase 30 · Business plans and funding proposals

Open **Management → Production planner → Business plans** to turn a saved scenario into a printable proposal. See the [business plan guide](docs/BUSINESS_PLANS.md).

## Phase 29 · Production planning

Open **Management → Production planner** to estimate the land or animals needed for a sales target, compare costs and test a lower yield and price. Try the [egg and maize examples](docs/PLANNING.md).

## Phase 28 · Agricultural market intelligence

Open **Market intelligence** for four weeks of reviewed asking prices, demand, supply and role-restricted production summaries. See [how to read the comparisons](docs/MARKET_INTELLIGENCE.md).

## Phase 27 · Personal notifications

Open **Notifications** beside the module heading to see trade updates and farm reminders, filter unread items and open the relevant module. See [notification rules](docs/NOTIFICATIONS.md).

## Phase 26 · Verified buyer reviews

Open **Orders → View and write reviews** for farm and carrier feedback. Market and Logistics show averages with sample counts. See [how ratings work](docs/REVIEWS.md).

## Phase 25 · Buyer disputes and simulated refunds

In **Logistics**, report a delivery problem before confirming receipt. An independent reviewer can refund all or part of each simulated allocation. See [disputes and evidence](docs/DISPUTES.md).

## Phase 24 · Simulated delivery escrow

Open an accepted vehicle booking in **Logistics** to preview one simulated payment for produce and transport. See [the M950 example](docs/ESCROW.md) for release, refund and review rules.

## Phase 23 · Multi-farm collections

In **Logistics**, combine confirmed orders into one vehicle booking, follow each handover and download one receipt after delivery. See [the 15-tray trip](docs/FREIGHT.md).

## Phase 22 · Transport marketplace

Open **Logistics** to invite carriers for a confirmed order, compare all-in prices and track the winning booking. See [the delivery walkthrough](docs/FREIGHT.md).

## Phase 21 · Pickup maps and trip costs

Farm owners can publish a meeting point. Buyers can plan collections, compare fuel with a transport quote and open confirmed destinations in Google Maps. See [pickup routes](docs/ROUTES.md).

## Phase 20 · Nearby orders across farms

Open **Market** to compare single offers and combined pickup options. Independent sellers can fill one request without joining a cooperative. See [the 15-tray walkthrough](docs/NEARBY.md) for the pickup and reservation rules.

## Phase 19 · Pilot review

Use **View overview** after sign-in for stock, active orders and crop plans. Find a module in the desktop sidebar or open **Modules** on a phone. Cooperative offers remain available through the separate Cooperatives module.

Read the [18-phase review](docs/REVIEW.md) and [private staging checklist](docs/STAGING.md). Deployment is on hold pending a new VPS.

## Start locally

Use Docker Compose v2 and Python 3. Run from the repository root on a new installation.

```sh
python3 scripts/configure.py
docker compose up --build -d
docker compose ps -a
```

Wait for migrate to exit successfully. Open http://localhost:3000 and choose Create account. See [account setup and farm team permissions](docs/ACCOUNTS.md). Open http://localhost:8000/docs to explore API schemas. Stop with `docker compose down`. This preserves the database. Do not regenerate .env for an existing volume.

## Farm and land management

Open **Land** in an owner or manager workspace to map field boundaries, calculate hectares, record soil and irrigation activities and plan crops. Owners can attach sample PDFs. See the [land guide](docs/LAND.md) for access rules and map settings.

## Production

Open [Production](docs/PRODUCTION.md) to register flocks or herds, record feed, output, deaths and harvests, review net stock and publish eligible packs. Farm cash totals use manual entries.

## Livestock

Sign in with a farmer account and open **Livestock** to register an individual animal. Follow the [passport and sale walkthrough](docs/LIVESTOCK.md) with a separate buyer account. A transfer needs both confirmations and a manual review in the test database.

## Animal health

Open **Animal health** as a farmer owner or buyer to find a provider by district and species, share observations and view passport visits and follow-up dates. See the [veterinary pilot walkthrough](docs/HEALTH.md) for manual credential review and data sharing limits.

## Clinic pharmacy

A verified provider can open **Animal health → Stock by batch** to receive fictional products, quarantine a batch and authorise stock for an active referral. See [Clinic pharmacy](docs/PHARMACY.md) for the training workflow and livestock holds.

## Research and forecasts

Open **Insights** as a registered farmer owner or manager to compare four weeks of usable output, see seven-day egg and milk estimates, and review crop plans. District sharing is off by default. See [Research Information Tank](docs/INSIGHTS.md) for participation, coverage and review.

## Soil reports and field advice

Open **Soil tests** as a farm owner to request a test for a mapped field. The [soil pilot guide](docs/LABS.md) explains provider enrolment, laboratory reports, independent advice and withdrawal.

## Cooperatives

Open **Cooperatives** with a registered owner or buyer account. Farm owners can start a group, approve members, share eligible offers and pool supply requests. Buyers can reserve compatible packs across farms. See the [cooperative walkthrough](docs/COOPERATIVES.md).

## Transport and equipment hire

Open **Logistics** to find vehicles or equipment by district, request a time slot and track handovers. Providers need an owner workspace with a farm site. See [Logistics](docs/LOGISTICS.md) for the pilot rules and limitations.

## Farm finance

Open **Finance** to submit a synthetic loan or insurance enquiry or compare simulated payment results for collected orders. See [Finance pilot](docs/FINANCE.md) for reviewer setup and the boundary between simulation and external services.

## Weather and harvest planning

Open **Weather** in a registered farmer workspace to enter forecasts, configure site limits and compare flagged days with crop plans. Workers see assigned sites. External retrieval is disabled by default. See [Weather](docs/WEATHER.md) for setup and privacy.

## Optional seeded demonstration

Run `docker compose run --rm --no-deps -e IFARM_DEMO=1 migrate python -m api.demo` to create two eight-hour passes on a disposable installation. Use Demo pass in two separate tabs.

1. The manager starts with 600 eggs at 30 eggs per tray. Log production or a loss and verify the stock balance.
2. Search as the buyer near Maputsoe at longitude 27.9, latitude −28.9. Reserve 15 trays at M60 each.
3. Refresh the manager view, confirm the order and mark collected after simulated handover. Verify M900 and five trays remaining if you started with 20. A receipt is a collection record only.
4. Add a maize forecast in kilograms. Check that it stays separate from available inventory.

## Repository guide

- [API routes and OpenAPI contract](docs/API.md)

- [Pilot scope and long-term roadmap](docs/ROADMAP.md)
- [Operating boundaries, backups and release gates](docs/OPERATIONS.md)
- [Database dictionary](database/tables.csv), [ER diagrams](database/diagrams), [SQL details](database/README.md) and [migrations](migrations)
- [FastAPI](api), [web](web), [mobile](mobile) and [tests](tests)
- [Local verification instructions](docs/TESTING.md)

The web pilot includes local farmer and buyer accounts, recovery codes, staff invitations and site-specific production permissions.  The schema covers later services whose APIs and screens are still pending. Mailbox verification and production hardening remain pending. No partner APIs, SMS, funds or live infrastructure are connected.

## Farmer knowledge centre

Open **Learn** with a registered account to study egg packing, maize stock and weather records in English or Sesotho. Save a guide, try its quiz or ask an enrolled adviser a private question. See [Learning and extension](docs/LEARNING.md) for the walkthrough and pilot limits.

## District outlook

Open **Districts** to compare four completed weeks across Lesotho’s ten districts. The [district guide](docs/DISTRICTS.md) explains voluntary market reports, review and coverage. Gaps reflect synthetic survey participants only.

## Farm accounting

Registered owners and managers can open **Accounting** to record cash, review monthly income and expenses, allocate costs to products and compare a plan with recorded cash. [Farm accounting](docs/ACCOUNTING.md) explains the shared Production cashbook, unit costs and separate cooperative order figures.

## Workforce and gross payroll

Open **Workforce** to record attendance and assign tasks. Farm owners can register contracts, review gross pay, issue printable payslips and record completed wage payments in Accounting. See the [workforce guide](docs/WORKFORCE.md) for the pilot rules and limits.

## Machinery

Open **Machinery** to register private equipment or link existing Logistics listings. Record fuel, operating time, service dates, breakdowns, repairs and paid costs. The [machinery guide](docs/MACHINERY.md) explains rental suspension and estimated asset values.
