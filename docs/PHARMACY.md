# Clinic pharmacy pilot · Phase 7

Use a disposable database at Alembic revision 008 and the synthetic accounts in [Animal health](HEALTH.md). The only catalogue entries are two fictional training packs. This simulation combines dispensing and recording a completed visit. It cannot prescribe or supply real medication.

## Walkthrough

1. Sign in as an approved test provider and refresh Animal health. Under **Stock by batch**, choose **Receive stock**. Select Training pack A, a fictional supplier, batch LOT7, a future expiry and two packs. Pack A creates a simulated vaccination entry. Pack B creates a treatment entry. Only the batch code, product and count travel with the passport.
2. From the farmer session send a referral. In the provider inbox open **Authorise clinic stock**, select LOT7 and enter one pack. This records the assigned provider's decision for this referral. It reserves no stock. Cancel to change the selection.
3. Review the batch, enter a private assessment and optional follow-up date, then choose **Dispense and close referral**. Confirm one pack remains. Refresh the farmer's health history and check the passport entry. A failed transaction leaves the visit and stock unchanged.
4. Open the batch and enter a quarantine reason to block all further issues from it. This is permanent in the pilot. Previously recorded visits remain in history. Review dispensing history separately. No external recall notices are sent.

The API checks the practice, active provider, referral, consent, ownership period, expiry and stock before completing a visit. A batch is usable through its stated expiry day in Lesotho. Each practice has private inventory separate from agricultural lots. Direct visits recorded without clinic packs leave stock unchanged. Authorisations become unusable when their referral closes or access ends.

## Animal sale holds

Every new vaccination or treatment event, including direct entries, places a hold on the individual animal, closes its listing and cancels pending pilot transfers. Earlier records are not backfilled. Review earlier records separately before reusing an existing pilot. Holds do not expire automatically. A follow-up date never clears a hold.

Only a trusted test operator can record a clearance after checking evidence from the visit's still-verified provider. Use these commands with synthetic IDs in an isolated test database. The function checks the recorded provider and requires an evidence reference. It cannot authenticate the operator's external evidence.

```sql
SELECT h.care_event, r.professional_id, h.animal_id
FROM ifarm.care_hold c JOIN ifarm.health_case h ON h.care_event=c.care_event
JOIN ifarm.referral r ON r.health_case_id=h.id
WHERE c.cleared_by IS NULL;

SELECT ifarm.clear_care_hold(:'care_event', :'professional_id', 'example-review');
```

Clearing one hold preserves unrelated flags. Listing again requires a new offer. Before field use, link individual animals to production lots, implement approved product and supplier registries, separate prescribing, dispensing and administration, and validate restriction and recall workflows with local veterinary professionals. The pilot does not block sales of derived products such as eggs or milk.
