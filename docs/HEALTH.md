# Veterinary care pilot · Phase 6

Use synthetic examples only in a disposable database at Alembic revision 007. This workflow is a simulation. It has no live providers, emergency dispatch, diagnosis service or prescribing capability.

## Try the full journey

1. Use separate browser profiles for a farmer owner and a provider. Use a separate existing farmer or buyer account for the provider's own workspace. Create a third independent test account for credential review. Worker and manager sessions cannot open Animal health. A manager with access to Livestock can still see the animal's passport entries.
2. In the provider workspace, open **Animal health → Register as a veterinary provider**. Enter a sample practice, species, district, issuer, unique licence, expiry date and evidence reference. The pilot saves the reference and its checksum. It does not receive a licence scan. Pending applications are absent from search.
3. After independent verification, register a matching animal in **Livestock** as the farmer. Open **Animal health**, choose the animal and filter by district. Results match the animal's species and valid credentials. The district is the provider's stated service area. No farm GPS location is shared.
4. Describe the symptoms without personal details, set the priority and consent to sharing with one provider. Priority is the farmer's selection. Urgent cases sort first in the provider inbox. No message goes to an external service.
5. Refresh the provider workspace. The provider sees only the referral identifier, species, observations and priority. Enter a private assessment, a visit date and a separate passport entry for an examination, vaccination or treatment. Include a fictional product and batch if relevant. Set an optional next visit date. Saving closes the referral.
6. Refresh the farmer workspace to see the assessment, passport history and follow-up schedule. Dates use Africa/Maseru. These are recorded dates and remain visible after later visits. The pilot does not reconcile completed reminders or send alerts.

## Manual credential verification

Use the migration owner on a disposable database. Check the sample credential and evidence reference outside the application. The operator must identify the independent reviewer. This step is simulated and has no licensing authority connection.

```sql
SELECT id, practice_name, issuer, licence, valid_to, evidence_ref
FROM ifarm.professional WHERE verified_by IS NULL AND district_id IS NOT NULL;

-- Set both psql variables to the selected synthetic UUIDs.
SELECT ifarm.verify_vet(:'application_id', :'reviewer_account_id');
```

The reviewer must be enabled, distinct from the applicant and outside the applicant's organisation. Only the database operator can invoke this function. The application has no approval endpoint. Provider access depends on the verified account and workspace, active membership and unexpired credentials.

## Sharing and custody

Consent is limited to one referral and 168 hours. The referring workspace can withdraw it. The server checks access again when saving a visit. Review, withdrawal, expiry or a transfer ends access for that referral. A provider who already viewed data may retain it on screen until refresh. No system can retract information already copied.

The referring workspace keeps its case and assessment. Subsequent owners see only the passport entry and follow-up date. Avoid personal data in this entry. Direct visit recording leaves clinic stock unchanged. New vaccination and treatment entries block animal sales under revision 008. Use the [clinic pharmacy](PHARMACY.md) workflow for simulated inventory issues. No real prescription or withdrawal certification is produced.

Before field use, add verified clinical identities, credential renewal and revocation workflows, appointment availability, audited clinical documents, authorised medication and batch records, reviewed restrictions on affected animals and lots, and local veterinary oversight.
