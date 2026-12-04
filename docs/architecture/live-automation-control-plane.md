# Live Supabase automation control plane

## Frontend configuration

Set these build-time variables in the frontend hosting environment:

- `VITE_SUPABASE_URL`: the Supabase project URL.
- `VITE_SUPABASE_ANON_KEY`: the project's publishable/anon key.

Only the public anon/publishable key belongs in a browser. Never expose
`service_role`, database passwords, worker secrets, or provider credentials.

The UI uses Supabase Auth password sign-in and the authenticated PostgREST API.
The session is kept in `sessionStorage` (not localStorage) and refreshed when
it is close to expiry. Sign out removes the browser session and requests server
logout.

## Organization selection

The first version deliberately supports exactly one active organization per
signed-in account. If the account has zero or multiple active memberships, the
control panel fails closed and asks for organization setup/selection rather
than guessing a tenant.

## Supported workflow

- Read active organization membership, automation rules, and recent run history.
- Create an inactive draft for `crm.lead.qualified` →
  `crm.create_follow_up_draft`.
- Explicitly approve and activate via `activate_automation_rule`.
- Pause active rules via `pause_automation_rule`.

The database enforces `automations.rules.manage`, tenant RLS, and the current
approver's permissions. The CRM executor separately rechecks the approver's
`crm.leads.update` permission when it processes the event.

The local demo controls remain separate and are clearly labelled as demo state.
No browser request invokes worker-only RPCs. The frontend never receives a
service-role credential.

## Backend prerequisites

The reviewed migrations through `0010_crm_follow_up_automation_executor.sql`
must be applied to the target Supabase project through the approved migration
process. CRM and Automations modules must be enabled for the organization, and
the organization must explicitly subscribe the Automations module to
`crm.lead.qualified` v1. The Edge worker must be deployed and configured
separately before an activated rule can process events.

## Limitations

- Password sign-in only; OAuth, MFA UX, password recovery, invitations, and
  multi-organization switching are not included in this first control-plane UI.
- The panel displays the organization UUID rather than exposing a guessed name.
- The live panel does not imply that migrations or Edge Functions have been
  deployed. This repository change does not mutate a hosted Supabase project.
