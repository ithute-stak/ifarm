# Livestock pilot · Phase 5

Use two separate browser profiles with synthetic accounts and records. Use a disposable installation at Alembic revision 006. This web pilot records a workspace's claim of ownership. It cannot verify a real owner, certify movement or settle a payment.

## Try a passport

1. In a farmer workspace open **Livestock → Register an animal**. Enter a cow, an ear tag, the issuer and a sample proof reference. Mark an approximate birth date as estimated. Register a younger calf and select the cow as dam. Parents must be older animals of the same species, with the corresponding sex, in your workspace.
2. Select the tag. Download the QR image and paste its scanned number into search. The code contains only the stable passport number. It grants no access. Add another tag for an RFID identifier. The pilot accepts typed or pasted values and has no integrated hardware reader.
3. Attach a sample animal photo. The API accepts JPEG or PNG up to 2 MiB and 12 MP and stores a re-encoded JPEG thumbnail. Enter two dated weights in kilograms and a breeding note. The history appears newest first. Keep personal details out of photos and notes. They travel with the passport.
4. Owners and managers can register animals. Current owner workspaces can maintain their animals, including animals acquired by buyer accounts. Managers can keep records and report problems. Only owner and buyer roles can trade. Site workers have no passport access. Individual records are separate from production group counts.

## Try a sale

1. Select **Offer for sale**. For M5,800 enter 580000 lisente and leave both auction fields blank. Other participating workspaces see the passport number, species, breed, latest weight and listing terms. Owner details, tag numbers, notes and photos stay private.
2. In a separate buyer account refresh livestock and request purchase. Check the amount and confirm separately in each workspace. Either party may cancel before completion. Both confirmations leave ownership unchanged pending review.
3. For an auction, supply the closing time in the device time zone and the minimum bid increase. The opening price is the reserve. Refresh for current bids. The seller can withdraw before the first bid. After the deadline the seller refreshes and closes the auction to open a transfer for the highest bidder. With no bids it closes without a transfer.
4. Try reporting a lost or stolen animal or an ownership dispute on another sample. An open report removes the offer and cancels a pending transfer. There is no self-service clearance. Leave flagged fixtures blocked.

## Operator review in an isolated test database

A trusted database operator must check the sample evidence and both parties independently. Use the migration owner for the review function only. Never give this role to the web service. The reviewer UUID must identify an enabled account outside both organisations. The operator supplies that identity manually. The function checks separation of duties but cannot authenticate an external inspector.

```sql
-- Use psql variables with synthetic IDs in a disposable database.
SELECT id, animal_id, agreed_minor FROM ifarm.transfer
WHERE listing_id IS NOT NULL AND completed_at IS NULL AND cancelled_at IS NULL
AND seller_confirmed IS NOT NULL AND buyer_confirmed IS NOT NULL;

SELECT ifarm.review_passport(:'transfer_id', :'reviewer_id',
                             'sample-inspection', 'sample-settlement');
```

Refresh both accounts. The buyer sees the same number and dated ownership periods. The seller retains the sale record and loses private passport access. The audit log records the review. The runtime login cannot invoke the review function.

Before field use, implement authenticated inspector workflows, evidence checks, reviewed dispute resolution, tag replacement, physical handover, retention rules and reconciliation with herd totals. No official registry, native app integration or live auction service is connected.
