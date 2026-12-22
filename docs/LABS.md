# Soil reports and expert advice · Phase 9

Use fictional records on a disposable installation at revision 010. This pilot stores structured soil chemistry results and human feedback. It has no external laboratory connection, signed certificates or automated agronomic recommendations.

## Set up three workspaces

Create one farmer account and two separate synthetic buyer accounts for the assigned laboratory and adviser. Use separate browser profiles. The buyer accounts provide isolated workspaces. The trusted operator assigns specialist access after checking sample evidence. No account can enrol itself through the app.

With the database owner on the test instance, set the psql variables to the two synthetic email addresses and run the following. Check that each insert creates one row.

```sql
INSERT INTO ifarm.soil_provider(person,role,title,valid_to,evidence)
SELECT person,'lab','Demo Soil Lab',current_date+60,'sample-lab-check'
FROM ifarm.login_profile WHERE email=lower(:'lab_email');

INSERT INTO ifarm.soil_provider(person,role,title,valid_to,evidence)
SELECT person,'adviser','Demo Adviser',current_date+60,'sample-adviser-check'
FROM ifarm.login_profile WHERE email=lower(:'adviser_email');
```

Each enrolment covers a single account in its home workspace. Use a dedicated account and a non-personal display name. Set disabled_at to now() on the enrolment to suspend access. The directory is visible to registered farm owners.

## Walk through one request

1. **Farmer** — Create a field in Land. Open Soil tests and select the field, laboratory and adviser. Confirm sharing and request the test. The request records the field ID and revision. Keep its sample reference for the simulated handoff and choose Mark collected.
2. **Laboratory** — Refresh Soil tests. Match the reference and confirm receipt. Enter a method reference and a fictional pH result. Organic matter in percent and conductivity in dS/m are optional. Submit a complete report. The system records the submitting account in the audit log.
3. **Adviser** — Refresh Soil tests after submission. Review the measurements, enter feedback and choose a review date. Only one advice entry is accepted for each version.
4. **Farmer** — Refresh to see the report, feedback and review date. A corrected report creates another version and marks earlier feedback superseded. The adviser must review the new version separately.
5. **Farmer** — Withdraw sample consent to end both providers' access. The farm retains its reports. Refresh both provider views to confirm removal.

## Limits and privacy

Consent is specific to one sample and lasts at most 30 days. Provider expiry or suspension also disables sharing while either provider is ineligible. The server rechecks consent on access. Previously viewed copies cannot be recalled. The laboratory sees the reference, provider names, timestamps and report history. The adviser sees that information only after the first report. The laboratory cannot see adviser feedback. Field names, boundaries, owner identity and GPS data stay out of the provider response. Do not enter identifying details in free text.

The field revision is a reference. Historical boundary geometry is not copied. The pilot records a report checksum and metadata alongside the measurements. It does not store a signed PDF or verify a physical chain of custody. Soil results are excluded from district production reporting. Future field use requires credential verification, authenticated handoffs, report provenance, retention rules and an audited advice correction process.
