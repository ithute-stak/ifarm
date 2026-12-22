# Nearby split orders · Phase 20

## Try the Maputsoe example

1. Two independent farmers publish available egg stock. Use the same pack label, 30 eggs per tray, the same grade and M60 per tray. Give each a different public pickup area. Offer eight trays at one and seven at the other.
2. As a buyer, select **Market**, choose chicken eggs, enter 15 packs, the search radius in metres and the search point. Select **Search nearby**. Only public pickup locations are used for distance. A cooperative membership is unnecessary.
3. Check each area, pack definition, quantity and subtotal. Eight trays cost M480 and seven cost M420. Select **Reserve all 15 packs · M900.00** to hold both orders together. This does not transfer money.
4. Open **Orders**. Each line has its own status, deadline and pickup area. Match the shared checkout reference across the two orders. Each seller confirms and records collection separately. One seller cancelling after reservation does not cancel another seller's order.
5. If the result changes before checkout, check Orders and search again. The application does not widen the radius, substitute a different price or accept a partial quantity automatically.

## How matching works

The regular market still shows single offers that cover the full request. For each product and compatible pack group, the planner fills the requested count in two ways. One starts with the cheapest packs, breaking ties by distance. The other starts with the nearest pickups, breaking ties by price. Each takes only what is needed from the final offer. Identical allocations appear once. Only allocations needing multiple offers appear in the combined section. The illustrated price excludes travel and delivery. Distances are straight-line distances from the original search point, rounded for display. Neither option optimises a driving route.

Pack name, base unit, size and grade must match. For example, two farmers with 25 kg bags of the same grade of maize can combine stock. A 50 kg bag cannot be substituted. Unknown grades can combine only with other unknown grades. Check quality before collection. Multiple eligible lots may belong to one farm. Each offer is a separate order.

The pilot returns up to 20 plans with up to 50 offers each. Only positive LSL prices and available, released, unrestricted, unexpired stock from other workspaces are eligible. The query does not store raw buyer coordinates. The server recomputes the allocation before placing holds in stable offer order using the same database transaction as the checkout record. Existing holds and cooperative reservations reduce available stock.

## Pilot limits

Use synthetic data. A plan is a preview. Existing reservation deadlines still apply. Check individual statuses after checkout. Refresh the workspace after a lost response before trying a new checkout. The web retry key lasts for the current search only. The pre-existing workspace view displays the latest 100 order lines. Public pickup areas are approximate and do not provide turn-by-turn directions.

See [pickup routes](ROUTES.md) for optional maps and fuel estimates before checkout.
