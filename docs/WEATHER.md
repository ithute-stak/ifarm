# Weather and harvest planning · Phase 13

Use synthetic sites in a disposable installation at revision 014. The Weather tab covers today and the following six days in Africa/Maseru. The pilot provides planning reminders. Consult official warnings for safety decisions.

## Try the dashboard

1. Register a farm and add a crop forecast in Crops with a harvest window overlapping this week.
2. In Weather choose that site and open **Enter a daily forecast**. Enter a minimum of −2°C, maximum of 20°C, 0 mm precipitation and 12 km/h maximum wind for a day inside the harvest window.
3. Save. The low temperature reminder appears on the daily card and beside the crop plan. Check the source and saved time. A missing day appears as No forecast. Recorded zero precipitation counts as data.
4. Mark the alert read. Only your account changes. Workers see their assigned sites and can acknowledge reminders. Owners and managers can replace a forecast or update site limits. A replacement or limit change requires fresh acknowledgement.
5. Reload the outlook to see updates. No text, email, push or automatic background refresh is sent.

## Interpretation

Default example limits are a minimum at or below 0°C, maximum at or above 35°C, total precipitation at or above 25 mm and maximum wind at or above 50 km/h. These values are configurable test settings. They have no crop-specific calibration. One flagged day can have multiple reasons.

Records at least 24 hours old are marked outdated. Freshness uses the local save time. It cannot establish when a model originally ran. Stale days are excluded from active reminders and the precipitation subtotal. The subtotal includes only the fresh days shown. No values are imputed.

Harvest planning uses the latest estimate for open seasons without a recorded harvest, at the selected site. It does not adjust crop yield, inventory, prices or reservations.

## Optional provider

The default IFARM_OPEN_METEO=0 keeps retrieval disabled. For an authorised test installation, check the [Open-Meteo forecast documentation](https://open-meteo.com/en/docs) and [usage terms](https://open-meteo.com/en/terms) before activation. Set IFARM_OPEN_METEO=1 in the Compose environment and recreate the API service. Do not enable with private farm locations without permission.

Only a registered owner can explicitly select **Get forecasts from Open-Meteo** and agree to an individual request. The server sends longitude and latitude rounded to one decimal place, requested variables, units, time zone and day count to the fixed HTTPS forecast endpoint. This still discloses an approximate location and may reduce local accuracy. Farm IDs, account names, crops and exact field boundaries are excluded. Keep request URLs out of logs.

A successful import replaces all seven displayed days, including manual entries. Previous entries remain in database history. The service checks dates, units, missing values and numeric ranges before saving, and prevents another import for 30 minutes. A failed request retains the previous data. The pilot uses mocked responses in tests. Verify live responses and local accuracy before any field trial.

Weather data attribution for imported forecasts goes to [Open-Meteo](https://open-meteo.com/). The UI labels the source on each day.
