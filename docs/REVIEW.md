# iFarm Lesotho · Phase 19 pilot review

Reviewed the merged Phase 18 code at a118c18, schema revision 019, against the original farmer, buyer and livestock journeys. Findings are based on the repository, synthetic tests and browser flows. No real farms, external partners or government systems were tested. The application is suitable for a controlled demonstration with fictional data. Field onboarding remains gated by the items below.

**Phase 20 update.** The [nearby split-order pilot](NEARBY.md) now addresses the original first priority below. This document preserves the Phase 19 baseline.

## The Maputsoe test

Theko needs 15 trays of 30 eggs. In Market, a single eligible offer of 20 trays at M60 can fulfil this request for M900. Collection leaves five trays. The search radius uses a pickup point. The buyer does not need the private farm position.

If two different farms offer eight and seven compatible trays, a cooperative can reserve both in one checkout. That requires both farmers to share their offers with the same group. The cooperative planner selects by price and collection area. It cannot yet automatically combine independent farms within the original radius. Phase 19 adds a route from an empty search to cooperative offers. Recheck product, pack size, quantity and pickup areas there.

**Highest priority after the demo** is one nearby split-order flow. Preserve the buyer's radius and quantity, show named public pickup points, let the buyer confirm all stops, then reserve every line atomically. Test out-of-radius sellers, different tray sizes, simultaneous purchases and one withdrawn offer. Do not widen the radius without the buyer's choice.

## Coverage by phase

| Phase | Demonstrable behaviour | Remaining gap or pilot boundary |
|---|---|---|
| 1 · [Market and orders](API.md) | Pickup search, holds, handover and stock protection | Independent nearby farms cannot yet fill a single split basket |
| 2 · [Accounts](ACCOUNTS.md) | Local registration, recovery codes and invitations | Mailbox ownership and real-world identity remain unverified |
| 3 · [Land](LAND.md) | Private sites, field boundaries and area | No official land ownership verification |
| 4 · [Production](PRODUCTION.md) | Daily flocks, rejects, maize forecasts and actual harvest lots | Corrections and physical inventory reconciliation need field trials |
| 5 · [Livestock](LIVESTOCK.md) | Passport, QR, weight, sale, auction and reviewed transfer | Legal ownership and movement approval remain external |
| 6 · [Animal health](HEALTH.md) | District and species matching, consent and visit history | Credential review is manual. No diagnosis or emergency dispatch |
| 7 · [Pharmacy](PHARMACY.md) | Fictional batch stock, provider authorisation and holds | Training products only. No automated prescription |
| 8 · [Insights](INSIGHTS.md) | Farm trends and reviewed district production | Small reporting groups are suppressed. Coverage is incomplete |
| 9 · [Soil testing](LABS.md) | Field sample, lab result and advice | Pilot provider enrolment and results require people |
| 10 · [Cooperatives](COOPERATIVES.md) | Member approval, pooled demand and split sales | Shared offers only. No route optimisation |
| 11 · [Logistics](LOGISTICS.md) | Vehicle dispatch and equipment booking calendars | Handover depends on user confirmation |
| 12 · [Finance](FINANCE.md) | Referrals and simulated payment reconciliation | No lender, insurer or payment service moves money |
| 13 · [Weather](WEATHER.md) | Manual forecasts and site alerts | External lookup stays disabled for staging |
| 14 · [Learning](LEARNING.md) | Bilingual guides, quizzes and private questions | Sesotho review and wider adviser coverage remain pending |
| 15 · [Districts](DISTRICTS.md) | Ten district tiles, reviewed survey gaps and price trends | Voluntary data cannot establish a national shortage |
| 16 · [Accounting](ACCOUNTING.md) | Monthly cash, budgets and product costs | Collected goods and cash receipts require separate checks |
| 17 · [Workforce](WORKFORCE.md) | Attendance, tasks, gross pay and printable slips | No tax, net pay, contract amendments or reversals |
| 18 · [Machinery](MACHINERY.md) | Usage, maintenance, rental suspension and operating costs | Values are estimates. Renters need separate communication |

## Field readiness priorities

1. Complete the nearby split-order acceptance tests above and reconcile the original 15-tray example against real pickup distances using test locations.
2. Validate maize in kilograms from forecast through graded harvest, storage loss and partial collection. A forecast alone must never become available stock.
3. Before collecting personal information, review account verification, privileged access, consent withdrawal, retention and restore procedures with the pilot operator. Test a backup restore in isolation.
4. Review provider verification and livestock transfer evidence with the responsible organisations. Keep simulated payments and training pharmacy data separate from live services.
5. Test the [Flutter pilot](../mobile/README.md) on real devices and poor connections. It currently covers a smaller set of stock and order tasks than the web interface. Complete offline retry protection and review the Sesotho interface with farmers.

## Phase 19 verification

The role-specific Overview uses the existing workspace response. It adds no database permissions or new data collection. Desktop navigation groups modules and accepts search terms such as tractor and payroll. On a phone, open Modules. Account and Sign out remain in the header.

Use [Testing](TESTING.md) for reproducible checks and [Staging](STAGING.md) for the future host. This review does not certify production readiness or authorise deployment.
