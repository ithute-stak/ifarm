# Simulated trip payments

Use synthetic accounts and orders. This is a local simulation. It does not hold funds, contact iPay, change accounting balances or issue a payment receipt.

## Try the 15-tray example

1. Confirm both farm orders and book a 15-pack vehicle for M50. Open **Logistics → My bookings** as the buyer before either farm hands over stock.
2. Check the order references and pickup areas. Eight trays at M60 allocate M480 to the first farm. Seven trays allocate M420 to the second. The accepted carrier quote adds M50 once.
3. Choose **Simulate holding M950.00** and confirm. The whole booking now has one demo reference. No payment information is requested. The simulation is optional for dispatch.
4. Each seller and the carrier can refresh **Logistics → My simulated allocations** to check their own amounts. Each seller confirms collection in Orders. Dispatch alone leaves the simulated split held.
5. After arrival the buyer confirms delivery. The booking and all shares update together. The combined delivery receipt remains proof of delivery only.

## Exceptions

| Event | Simulation outcome |
| --- | --- |
| Cancellation before collection with no dispute | Refunded. A new booking can have its own simulation. |
| Disputed order or cancellation after any collection | Review. No automatic refund or release. |
| Buyer confirms delivery after dispatch without an open dispute | Released to the recorded shares. |
| No hold before first collection | The booking continues without trip escrow. |

See [independent dispute review](DISPUTES.md) for resolution, refunds and release. The individual Finance simulator excludes orders already held, released or under review here. If an accepted booking has no preview, refresh and check for handovers or previous simulations.

## Integration boundary

The server calculates whole lisente from sale lines and the awarded booking price. The buyer submits the expected total for verification. The request ID identifies retries. The demo reference identifies the frozen split. Neither is a provider transaction ID. Future iPay work will need a separate provider adapter, verified payment events and reconciliation before external transfers are possible.
