# District outlook · Phase 15

Run revision 016 in a disposable pilot with fictional reports. Open **Districts**, select a product, week and measure, then choose a district tile. The diagram approximates relative positions. It does not show boundaries or farm locations. The four rows cover complete Monday–Sunday weeks in Africa/Maseru. Dark tiles exceed half the largest visible quantity for the selected measure. A dash means no reviewed figure. Colour scales change with the selection.

## Reading the results

- Owners and managers can see usable production from the existing [reviewed research pilot](INSIGHTS.md). Its original participation and withdrawal rules apply.
- Registered owners, managers and buyers can see reviewed survey totals. Production, survey offers and orders are separate measures. Never add them together.
- Five sellers offering 60 eggs each and five buyers requesting 90 each yield 300 offered, 450 requested and a gap of 150 eggs, equivalent to five trays of 30. A gap is a prompt to investigate coverage, timing and product compatibility. It cannot establish unmet orders or district food insecurity.
- Each seller gives one asking price per base unit in maloti. The median gives each seller equal weight. The dashboard compares only consecutive published weeks. Participants may change between weeks. These are asking prices, not transaction prices.

## Contribute voluntarily

Select the most recently completed week. Verify the district and product before submission. Owners report the quantity offered and unit asking price. Buyers report the quantity requested. Use whole units for individual items and bales. Confirm consent for this report only. The survey reads no orders or private production records. It reserves no stock.

One workspace can report one district per product and week. Withdraw from the same account to stop sharing. A withdrawn report cannot be replaced for that week. Publication ends at the earlier of study review expiry and 28 days after the reported week. Withdrawal hides affected releases on refresh. Previous views cannot be recalled. Internal records remain until the disposable database is destroyed.

## Operator review

Use the same trusted database operator as the production pilot. Workspaces are not independently verified people. Each side needs at least five workspaces and no contributor over 40% of its quantity. Check unusual prices, duplicates, extreme values, unit consistency and coverage before release. Leave uncertain groups unpublished.

```sql
SELECT d.name, p.code, p.base_unit, v.*
FROM ifarm.district_candidates v
JOIN ifarm.district d ON d.id=v.district_id
JOIN ifarm.product p ON p.id=v.product_id;
```

After independent review, bind the district and product UUIDs, week date, enabled nonparticipant reviewer account UUID and the exact ordered reports UUID array from that review. Keep identifiers private.

```sql
SELECT ifarm.district_publish(:district_id, :product_id, :week_start,
                              :reviewer, CAST(:reports AS uuid[]));
```

A changed cohort fails review. Each release is frozen. Late submissions cannot change a published total. To retire an erroneous release, the operator sets retired_at to now() on that district_release row. No replacement is published. The application login cannot publish or access raw submissions from other workspaces.

There is no live government feed, external analyst access, automatic publication or food emergency notification. Field rollout requires verified coverage, study approval, retention policy and validation of alert rules.
