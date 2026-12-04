# PostgreSQL security and module contract regression tests

Run against a disposable local PostgreSQL/Supabase database only.

1. Bootstrap the test-only Auth shim:
   `psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/bootstrap_auth_mock.sql`
2. Apply migrations in order: `0001_initial_schema.sql`, `0002_tenant_security_hardening.sql`, `0003_modular_business_foundation.sql`, `0004_rbac_and_domain_events.sql`, and `0005_event_dispatcher.sql`.
3. Run `verify_schema.sql`, `tenant_isolation.sql`, `modular_business_foundation.sql`, `rbac_and_domain_events.sql`, and `event_dispatcher.sql`.

The GitHub Actions workflow `.github/workflows/database.yml` executes this sequence on PostgreSQL 16. The Auth shim only supplies the claims and user table needed by these migrations; it does not emulate Supabase Auth or replace local Supabase testing.

All regression suites run inside transactions and roll back their fixtures. Never point these commands at a production or shared database.

The suites cover tenant isolation, module entitlements, job-profile assignment, granular permission boundaries, role escalation protection, event producer contracts, server-only outbox access, event fan-out, worker leases, acknowledgement, stale leases, retries and dead-letter transitions.

Event delivery is at least once. Every real consumer must implement idempotent side effects using the stable event ID; the database dispatcher alone cannot guarantee exactly-once business effects.