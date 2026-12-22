# Operating boundaries

Browser and mobile clients call FastAPI. The API uses a restricted SQLAlchemy connection. Set actor and organisation inside every transaction after validating the access pass. Never send identity settings from a client. The owner credentials are for migrations and synthetic demo creation only. Short-lived local passes are not a production identity service.

Read the SQL dictionary and diagrams in database/. The initial migration installs the 77-table design, grants and PostGIS. Revision 002 adds access_pass (a temporary, hashed credential table) and scoped API functions. Revision 003 adds account profiles, scoped staff invitations, attempt counters and accounts functions. Never install both the standalone baseline and Alembic on the same database. Keep historic migration files immutable. Use Alembic revisions for later changes. Migrations assume a dedicated cluster and role namespace.

## Before real records

- Verify mailbox ownership and identity, review staff access, harden recovery and add privileged MFA. Enforce least privilege, user consent, retention and audit policies. Configure TLS, private storage and secret rotation. Review pickup disclosure risks, including repeated distance queries.
- Add eligibility checks for all incoming lots. The demo creates released lots for simulated stock only. Add timed restrictions, stale stock prompts, signed collection checks, support queues and traceable reconciliation of corrections. Never rely on a client for stock or authorisation.
- Configure observability without payloads, coordinates or credentials. Monitor lot shortages, denied access, stale holds, queue age, failed deliveries and abnormal login activity. Implement worker claim/retry and dead-letter management before enabling notifications.
- Establish encrypted base backups, transaction log archiving and separate object recovery. Restore to isolated staging before each major change. Check current owners, open orders, receipt totals and restricted lots. Provisional objectives are 15 minutes of data and four hours to recover. No recovery SLA is established.
- On discrepancy pause affected writes, preserve evidence, reconcile ledger to physical stock and record approved corrections. Roll application code back only if schema compatibility is confirmed. Restore the last validated snapshot to an isolated database for irreversible changes.
- No deployment scripts target a real host. Use synthetic data in CI. Do not upload original research, farm coordinates, private keys, identity evidence or production database exports.
