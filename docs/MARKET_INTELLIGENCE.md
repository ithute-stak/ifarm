# Agricultural market intelligence

Open **Trade → Market intelligence** and choose a product. The chart covers four completed Monday–Sunday weeks in Lesotho. Select a week to change the district comparison. Choose an individual district under **Price series** or select its name in the ranking. Use **Refresh** to fetch newly published reports or remove withdrawn figures.

## Reading the dashboard

- Each district price is the median reported asking price for one base unit. The overall price averages the reviewed district medians, with equal weight per reporting district. It does not estimate transaction prices or a national price for all producers.
- Week-to-week changes average the price differences for districts reporting in both adjacent weeks. Coverage changes can make this differ from subtracting the two bars. No comparison is shown across missing weeks.
- Offered and requested quantities come from the same reviewed survey groups. The ranking uses requests minus offers, or the highest median asking price. The highlighted market is the largest positive difference, with ties in alphabetical order.
- Usable production comes separately from reviewed, consented production summaries for owners and managers. It can cover different districts and participants. Do not add output to offered quantities.
- A dash means no published measure. An observed zero remains zero. Products and units are kept separate. A district with only production data does not contribute to price or demand calculations.

For example, five synthetic sellers offering 60 eggs each and five buyers requesting 90 each produce a difference of 150 eggs, equivalent to five 30-egg trays. This suggests a market to investigate. It does not establish unfilled orders or a local food shortage. Check current offers, product quality, transport costs and confirmed buyers before trading.

## Coverage and privacy

The [district review rules](DISTRICTS.md) continue to govern publication, withdrawal and expiry. The API reuses the reviewed releases available to the current workspace and omits private reports. Workers cannot access the dashboard. No new database migration, external feed, live purchase or automatic publication is involved.
