# CRM follow-up automation executor v1

## Scope

The first executable action is `crm.create_follow_up_draft`. It creates one internal
CRM follow-up task for a still-qualified lead. It does not send email, WhatsApp, SMS,
or any external communication; it does not change the lead status or create a financial
record.

## Execution path

1. CRM emits the existing minimal `crm.lead.qualified` v1 outbox event.
2. An organization with CRM and Automations enabled explicitly subscribes the
   Automations module to that event.
3. The durable dispatcher leases the delivery to the existing Edge worker.
4. The Automation consumer matches active rules whose trigger and action codes match.
5. It checks the immutable available action catalog version, the approver's current
   CRM permission, and tenant/module boundaries.
6. It records an idempotent `automation_runs` row and calls the narrow CRM-owned
   `crm_create_follow_up_draft` contract.
7. CRM writes one `follow_up_tasks` row linked to the run; the run and event delivery
   are completed in the same database transaction.

## Safety behavior

- Deleted, lost, won, or opted-out leads are acknowledged without creating a task.
- Paused or absent rules create no task.
- A missing/revoked approver permission prevents execution.
- The task is internal, has no message body, and uses no external delivery channel.
- Replays are guarded by the run idempotency key and a unique CRM task/run reference.
- Only `service_role` can call the trusted consumer and CRM executor RPCs.
- No event payload or personal data is written to worker logs.
- No generic SQL, URL, code, or user-configured command is executed.

## Organization setup

Both CRM and Automations modules must be enabled. An organization administrator
must explicitly enable the `crm.lead.qualified` v1 subscription for subscriber
module `automations`, then create and explicitly activate the rule. The approver
must retain `crm.leads.update` at execution time.

## Release state

This migration is additive and intended for review through CI. It is not applied to
a hosted Supabase project by this change.
