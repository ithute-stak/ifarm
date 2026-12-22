# iFarm and RIT | database baseline 1.0

Target PostgreSQL 17 and PostGIS 3.5. Use a new dedicated database and a trusted migration owner. Do not run this baseline against an existing production database. This is SQL for a new installation, not an Alembic upgrade of another product.

## Reproduce

Install the PostGIS server extension package. Set PGHOST, PGPORT, PGDATABASE and PGUSER for a disposable database, with credentials supplied by your normal PostgreSQL client configuration. A cluster administrator must provision PostGIS and the group role, or run the initial installation. The migration revokes public schema creation from PUBLIC in this database. Confirm no unrelated users depend on that privilege. The PostGIS extension belongs in public.

    psql -X -v ON_ERROR_STOP=1 -f 001_ifarm.sql
    psql -X -v ON_ERROR_STOP=1 -f 002_runtime.sql
    psql -X -v ON_ERROR_STOP=1 -f 003_test.sql
    python -m pip install 'psycopg[binary]>=3.2,<4'
    python race_test.py

001 creates schema ifarm and seed reference rows. 002 creates a cluster-wide NOLOGIN role once. For another test database on the same cluster reuse the audited role by omitting CREATE ROLE only. 003 temporarily grants a read for an RLS test and rolls back its fixtures. Run on an empty installation. The race test commits simulated buyers and stock. Discard the test database afterward. Never run tests against live data. Keep schema owner credentials separate from the application. Capture a backup and test restoration before later migrations. Use a versioned follow-up migration for changes. No destructive rollback script is included.

## Trust model

Only a trusted application server should hold a login with the ifarm_runtime group. Do not give SQL access to mobile or web users. Middleware validates issuer and subject, chooses an active membership and sets both values using bound parameters inside EACH transaction. The session variables are trusted input, not authentication. Use READ COMMITTED and a short transaction per command. Sample with psycopg:

    with connection.transaction():
        connection.execute("select set_config('app.actor_id', %s, true), set_config('app.org_id', %s, true)", (str(user_id), str(org_id)))
        rows = connection.execute("select * from ifarm.nearby(%s,%s,%s,%s,%s)", ("EGG", 27.90, -28.9, 20000, 15)).fetchall()

Do not add blanket table grants. Runtime receives reference catalogues, nearby search and selected inventory/order commands. Security-definer functions depend on a protected owner, private schema, trusted public schema and a fixed search path. RLS policies on 59 tenant tables check membership and organisation for SELECT. They do not provide role-specific or site-specific entitlements. No general writes or private table reads are granted. The other 18 tables include catalogues and centrally controlled identity, passport and bridge records. Keep privileged functions, tables and internal views inaccessible to end users. Use separate narrow commands for staff, vet, research and support access before rollout. Audit logs cover selected tables and do not record reads. Add independent access logs and a retention policy.

## Example workflow

1. Provision accounts, organisations, roles, farm, site, pickup, lot and offer through a trusted onboarding process. See 003 for sample inserts. No default users or keys are shipped.
2. Managers post base units using post_stock(lot, event key, kind, signed quantity, occurrence time). Reuse the same key and timestamp on a retry. Stock events are authoritative. flock_day and harvest are observations and do not add stock automatically. Reconcile observations before posting, link source IDs in the future ingestion API and check grade totals.
3. Search using longitude before latitude, radius in metres and number of packs. Use a seller-chosen public meeting area. Nearby only returns offer data. Confirm pack label, currency, collection time and freshness in the API. Set valid_until as a mandatory refresh deadline.
4. Call hold_offer(offer, packs, expected minor price, expected pack size, request UUID, checkout UUID) as the buyer. For split orders use one transaction and one checkout ID, distinct request keys and consistent offer ordering. Abort the entire transaction on failure. Retry deadlocks with the same keys. Each call creates one seller order with one line.
5. A seller manager calls advance_sale(order, 'confirmed') then advance_sale(order, 'collected') after the application verifies handover. A held or confirmed order can be cancelled. Confirmed orders can enter dispute. Unconfirmed holds stop reserving units at expiry without a cleanup job. Add a worker for final expiry notifications and dispute resolution. No automatic provider settlement. The backend still needs buyer history, signed pickup evidence and a policy for cancellation.
6. complete_transfer is owner-only for simulation with prechecked evidence. It does not verify external documents or signatures. Require independent checks, historical non-overlap, immutable actor evidence and synchronised flag writing before opening live transfers.

## What is deferred

Tested core functions do not constitute the entire application. Several modules provide storage only. Implement consent evidence and withdrawal handling beyond active_participant, eligibility of all public reports, human review, treatment restrictions on future lots, pickup verification, verified provider callbacks, balanced accounting, auction bid rules, booking conflicts, legal review, disaster recovery and load testing before their relevant releases. Direct privileged inserts can bypass workflows. Do not grant application code direct mutation rights. Store only opaque file references, never payment secrets or raw ID scans. Review deletion and retention with local advisers.

## Contents

columns.csv, indexes.csv and constraints.csv come from a fresh installation. tables.csv contains descriptions. Each SVG shows foreign keys originating in one domain and related external tables. Arrows point from child to parent. Repeated organisation keys are suppressed in diagrams. The SQL and constraints.csv are definitive.
