# Delivery disputes in the iFarm pilot

Use fictional orders and evidence only. These actions change simulated allocations. They never contact a payment provider.

## Report a problem

Open **Logistics → My bookings**. On a held trip payment, select **Report a delivery problem** before confirming receipt. Choose damaged goods, missing quantity, wrong product or failed delivery. Include the affected pickup and quantity. Attach one optional still JPEG or PNG up to 1 MiB and six megapixels. The service resizes and re-encodes the image as a JPEG without the original file metadata. Avoid faces, addresses and identifying information in the image.

Submit once. The trip payment changes to review. Confirm receipt only if the delivery arrived. Doing so records the delivery while keeping the payment frozen. A cancellation after handover or a disputed sale also creates a case. The buyer can add one report to an automatic case while it is pending. A released payment cannot be reopened.

## Independent review

Reviewers are appointed by the pilot operator. The reviewer must use the appointed workspace and cannot have membership history with the buyer, any seller or the carrier. Only the buyer workspace and eligible reviewers can read the evidence. Reviewer access ends at resolution or appointment expiry. Evidence stays in the pilot database until the pilot data is removed.

In Logistics, check the case, photo and every share. Ordinary decisions require a completed or cancelled trip. A failed-delivery report can also be decided in transit, which cancels that booking. Record the refund amount in maloti for each line, including zero where appropriate. Refund uncollected goods in full. Check the totals and write a decision for the buyer before finalizing. Decisions are final. Refresh if another reviewer has already acted.

For a M950 trip, one damaged M60 tray could mean the following decision.

| Share | Original | Refunded | Released |
| --- | ---: | ---: | ---: |
| North farm | M480 | M60 | M420 |
| South farm | M420 | M0 | M420 |
| Carrier | M50 | M0 | M50 |
| Total | M950 | M60 | M890 |

Recipients see their own allocation and adjustment. The buyer sees the full decision. There is no live refund, appeal, stock return or automatic inventory correction.

## Operator setup

No reviewer is appointed automatically. In a disposable pilot database, use the migration role with a dedicated buyer or owner account and verified workspace. Bind the three parameters below after checking the membership. The date is inclusive. Expire an appointment by setting valid_until to a past date.

```sql
INSERT INTO ifarm.dispute_reviewer(person,workspace,valid_until)
SELECT account_id,org_id,:expiry FROM ifarm.membership
WHERE account_id=:person AND org_id=:workspace AND revoked_at IS NULL
AND role_code IN ('owner','buyer')
ON CONFLICT(person,workspace) DO UPDATE SET valid_until=excluded.valid_until;
```
