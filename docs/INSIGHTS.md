# Research Information Tank · Phase 8

Revision 009 adds a private **Insights** tab for registered farmer owners and managers. Use a disposable installation with fictional records. Farm analytics work without joining research.

## Read the farm dashboard

Dates follow Africa/Maseru. The four seven-day periods end yesterday. Each bar shows the recorded usable quantity (gross less rejected) relative to the highest week for that product. The day count measures days with at least one entry across the workspace. A missing report can understate the total. No bar is shown for an entirely missing week.

A chicken flock or cattle herd needs one report on each of the last seven complete days and a positive ending headcount. For example, 60 eggs collected and two rejected each day give 406 usable eggs. The dashboard repeats that quantity as the baseline for today and the next six days. It makes no adjustment for weather, season, changing headcount or demand. A zero report counts as a day. A missing day suppresses the estimate.

The crop section shows the latest farmer estimate and harvest window for each open season that has no recorded harvest and has not passed its expected end date. The first harvest hides the plan to avoid counting it twice. Neither forecast creates an offer, stock event or reservation.

## Participate in district reporting

Only an owner may join. Check the agreement and choose **Join research pilot**. Sharing runs for up to 90 days, capped at study review. The pilot processes the previous complete Monday–Sunday week at capture time. That week can include days before enrolment. Multiple farms under one workspace count once per district and product. Only positive usable totals contribute.

A district total needs five or more contributing workspaces and no workspace above 40% of the total. These are pilot settings. Workspaces are not independently verified farms. The resulting figures describe participants only. Do not extrapolate to national production or available stock.

Owners can withdraw in Insights. Reports containing the original permission disappear on the next read after withdrawal or expiry, even if the owner rejoins. Existing copies cannot be recalled. Internal snapshots retain opaque permission IDs for review. The pilot has no external data export or scheduled job.

## Operator checks on a test database

Only the trusted database operator runs these commands. Use an enabled independent reviewer's account UUID after manual review. The operator supplies the identity. The runtime login cannot publish.

```sql
SELECT ifarm.rit_capture();

SELECT w.id, d.name, p.code, p.base_unit, w.week_start, w.usable,
       cardinality(w.consent_ids) AS contributors, w.method
FROM ifarm.rit_valid w
JOIN ifarm.district d ON d.id=w.district_id
JOIN ifarm.product p ON p.id=w.product_id
WHERE w.released_at IS NULL;

-- Review coverage, units, missing reports and disclosure risk first.
SELECT ifarm.rit_release(:'report_id', :'reviewer_id');
```

One snapshot is allowed per district, product and week. Late records cannot change a frozen figure. To retract a mistaken figure, set retired_at to now() on that rit_week row and record the reason in the operator log. Do not delete and recapture it. Reports disappear four weeks after the reporting week ends.

Before field use, validate identity, consent language, retention, reviewer authentication, correction history and disclosure risk across releases. Laboratory referrals, agronomist advice and predictive model validation remain separate work.
