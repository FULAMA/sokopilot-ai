# SokoPilot AI — modular business architecture

## Decision

SokoPilot uses a modular multi-tenant platform: one shared core, sector-specific module recommendations, and organization-level module activation. The platform catalog is broad; an organization only receives the modules it explicitly enables.

## Domain distinctions

- **Sector**: the organization's business domain (retail, education, healthcare, etc.).
- **Module**: a bounded functional capability (CRM, accounting, inventory, HR, training, logistics, etc.).
- **Job profile**: the work performed by a member (accountant, teacher, cashier, driver, trainer, etc.).
- **Security role**: the legacy authorization level currently stored in `organization_memberships.role` (`owner`, `manager`, `sales`).
- **Permission**: an explicit action on a resource within an organization/module. A future permission migration must replace coarse legacy checks incrementally and preserve least privilege.

A job profile MUST NOT grant permissions by itself. A person may have several job profiles; authorization must be determined independently by security roles and granular permissions.

## Current database foundation

Migration `0003_modular_business_foundation.sql` adds:
- `business_sectors`, `business_modules`, `sector_modules`: shared catalogs and sector recommendations.
- `organization_sectors`: one or more sectors per tenant, with at most one primary sector.
- `organization_modules`: per-tenant module entitlements and JSON settings.
- `job_profiles`, `membership_job_profiles`: shared job catalog and multiple job profiles per member, with at most one primary profile per tenant membership.

Tenant-owned configuration uses RLS. Only tenant owners/managers can change sectors, module activation, and job-profile assignments. Catalogs are read-only for authenticated users and writable through trusted migrations/service role.

## Module catalog

The initial catalog covers workspace, identity/access, CRM, sales, marketing, customer support, finance, accounting, inventory, procurement, logistics, HR, payroll, training, education management, projects, documents, analytics, automations, integrations, AI assistant, and compliance/audit.

The sector catalogue includes retail, education, healthcare, hospitality, construction, professional services, manufacturing, logistics/transport, finance/insurance, agriculture, nonprofit, public sector, technology, media, and real estate.

Sector-module mappings are recommendations, not automatic entitlements. No module is silently activated for a tenant.

## Inter-module communication

Modules communicate through versioned domain events, not by reading or writing another module's private tables.

- A producer writes its business change and its `integration_outbox` event in the **same database transaction**. If either write fails, both roll back.
- `domain_event_catalog` is the shared contract registry: event type, owning module, versioned payload expectations and activation state.
- `module_event_subscriptions` declares which enabled modules consume an event for a particular organization.
- `module_event_deliveries` stores one durable delivery per organization, event and subscriber module.
- The server-side dispatcher claims bounded batches using row locks and `SKIP LOCKED`, with a lease token so crashed workers' deliveries can be reclaimed.
- Consumers acknowledge successful handling. Failures are retried with bounded exponential backoff and eventually move to a dead-letter state.
- Delivery is **at least once**, not exactly once. Each consumer must make its side effects idempotent using the stable event ID (and a unique processed-event record in its own bounded context).
- Event payloads contain identifiers and the minimum data needed to react. Never include passwords, access tokens, secrets, or unnecessary personal/financial data.
- External integrations and AI agents must use an authorized server-side adapter; they never receive direct database access or worker lease tokens.

### Example: a sale is closed

1. Sales commits the deal and emits `sales.deal.won`.
2. The outbox trigger creates deliveries for active subscribers in that organization.
3. Finance receives the event and creates its invoice using an idempotency key derived from the event ID.
4. Inventory reserves/updates stock according to its own rules.
5. Analytics updates its read model independently.
6. A failure in one consumer does not roll back the sale or block other consumers; the failed delivery is retried independently.

A module is not considered operationally integrated until its event contract, subscription, consumer, idempotency behavior, authorization and tenant-isolation tests are implemented.

## Security invariants

1. Never interpret a job profile as an authorization role.
2. Never trust a client-supplied `org_id`; every tenant-owned read/write is guarded by RLS.
3. Only owners/managers can activate modules or assign job profiles in this foundation.
4. Keep integration credentials outside tenant-editable JSON configuration; use trusted secret storage and server-side callbacks.
5. Do not activate AI automations without explicit human approval and auditable execution.
6. New modules must add tenant-isolation tests before being exposed to users.
7. Do not apply the baseline schema or migrations to a production Supabase project without an explicit backup, migration review, and approved deployment window.

## Current implementation stages

1. `0003_modular_business_foundation.sql`: sectors, modules, organization entitlements and job profiles.
2. `0004_rbac_and_domain_events.sql`: granular permission catalog, organization-defined roles, membership-role assignments and event contracts/subscriptions/outbox.
3. `0005_event_dispatcher.sql`: durable consumer deliveries, worker leases, acknowledgements, bounded retries and dead-letter handling.

## Remaining implementation stages

1. Obtain a green disposable-PostgreSQL CI run for migrations `0001`–`0005` and all regression suites.
2. Implement the server worker and consumer adapter, then prove crash recovery and idempotent side effects.
3. Migrate API and UI authorization from legacy role checks to granular permissions module by module.
4. Implement business bounded contexts with independent migrations, tests, event contracts and explicit dependencies.
5. Add operational monitoring, dead-letter replay controls, audit coverage and human approval for sensitive automation.
