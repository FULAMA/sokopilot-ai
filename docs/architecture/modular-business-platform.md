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

Migration `0002_modular_business_foundation.sql` adds:
- `business_sectors`, `business_modules`, `sector_modules`: shared catalogs and sector recommendations.
- `organization_sectors`: one or more sectors per tenant, with at most one primary sector.
- `organization_modules`: per-tenant module entitlements and JSON settings.
- `job_profiles`, `membership_job_profiles`: shared job catalog and multiple job profiles per member, with at most one primary profile per tenant membership.

Tenant-owned configuration uses RLS. Only tenant owners/managers can change sectors, module activation, and job-profile assignments. Catalogs are read-only for authenticated users and writable through trusted migrations/service role.

## Module catalog

The initial catalog covers workspace, identity/access, CRM, sales, marketing, customer support, finance, accounting, inventory, procurement, logistics, HR, payroll, training, education management, projects, documents, analytics, automations, integrations, AI assistant, and compliance/audit.

The sector catalogue includes retail, education, healthcare, hospitality, construction, professional services, manufacturing, logistics/transport, finance/insurance, agriculture, nonprofit, public sector, technology, media, and real estate.

Sector-module mappings are recommendations, not automatic entitlements. No module is silently activated for a tenant.

## Security invariants

1. Never interpret a job profile as an authorization role.
2. Never trust a client-supplied `org_id`; every tenant-owned read/write is guarded by RLS.
3. Only owners/managers can activate modules or assign job profiles in this foundation.
4. Keep integration credentials outside tenant-editable JSON configuration; use trusted secret storage and server-side callbacks.
5. Do not activate AI automations without explicit human approval and auditable execution.
6. New modules must add tenant-isolation tests before being exposed to users.
7. Do not apply the baseline schema or migrations to a production Supabase project without an explicit backup, migration review, and approved deployment window.

## Next implementation stages

1. Validate this catalog migration and its RLS regression tests on a disposable local Supabase instance.
2. Add granular permission catalog and organization-defined access roles; migrate legacy policies incrementally.
3. Add module-aware navigation/API guards and organization onboarding that recommends modules from sector selections without enabling them automatically.
4. Implement each module as a bounded context with independent migrations, tests, and explicit dependencies.
5. Add audit coverage for module activation, role/permission changes, and sensitive operations.
