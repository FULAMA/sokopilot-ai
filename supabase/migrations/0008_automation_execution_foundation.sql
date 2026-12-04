-- Secure automation lifecycle and append-only execution history.
-- This migration deliberately adds no action executor: only registered server-side
-- consumers may create execution records until an allowlisted executor is delivered.
begin;

alter table public.automation_rules
  add constraint automation_rules_org_id_id_key unique(org_id,id);

-- Replace legacy app_role-only policies with the sensitive RBAC permission.
drop policy if exists automations_insert_owner_manager on public.automation_rules;
drop policy if exists automations_update_owner_manager on public.automation_rules;
drop policy if exists automations_delete_owner_manager on public.automation_rules;

create policy automations_insert_authorized_draft
on public.automation_rules for insert to authenticated
with check (
  private.has_permission(org_id,'automations.rules.manage')
  and status='draft'
  and approved_by is null
  and approved_at is null
  and created_by=auth.uid()
);

create policy automations_update_authorized_draft
on public.automation_rules for update to authenticated
using (
  private.has_permission(org_id,'automations.rules.manage')
  and status in ('draft','paused')
)
with check (
  private.has_permission(org_id,'automations.rules.manage')
  and status in ('draft','paused')
);

create policy automations_delete_authorized_inactive
on public.automation_rules for delete to authenticated
using (
  private.has_permission(org_id,'automations.rules.manage')
  and status in ('draft','paused')
);

-- Activation is an explicit human approval action, not a direct status update.
create or replace function public.activate_automation_rule(p_rule_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_org_id uuid;
  v_status public.automation_status;
  v_approved_by uuid;
  v_approved_at timestamptz;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  select r.org_id,r.status,r.approved_by,r.approved_at
    into v_org_id,v_status,v_approved_by,v_approved_at
  from public.automation_rules r
  where r.id=p_rule_id
  for update;

  if not found then
    raise exception 'Automation rule not found' using errcode='P0002';
  end if;
  if not private.has_permission(v_org_id,'automations.rules.manage') then
    raise exception 'Automation management permission required' using errcode='42501';
  end if;
  if v_status not in ('draft','paused') then
    raise exception 'Only draft or paused rules can be activated' using errcode='22023';
  end if;

  update public.automation_rules
  set status='active',
      approved_by=coalesce(v_approved_by,auth.uid()),
      approved_at=coalesce(v_approved_at,clock_timestamp())
  where id=p_rule_id and org_id=v_org_id;

  return true;
end;
$$;

create or replace function public.pause_automation_rule(p_rule_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_org_id uuid;
  v_status public.automation_status;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode='28000';
  end if;

  select r.org_id,r.status into v_org_id,v_status
  from public.automation_rules r
  where r.id=p_rule_id
  for update;

  if not found then
    raise exception 'Automation rule not found' using errcode='P0002';
  end if;
  if not private.has_permission(v_org_id,'automations.rules.manage') then
    raise exception 'Automation management permission required' using errcode='42501';
  end if;
  if v_status <> 'active' then
    raise exception 'Only active rules can be paused' using errcode='22023';
  end if;

  update public.automation_rules
  set status='paused'
  where id=p_rule_id and org_id=v_org_id;

  return true;
end;
$$;

revoke all on function public.activate_automation_rule(uuid) from public,anon;
revoke all on function public.pause_automation_rule(uuid) from public,anon;
grant execute on function public.activate_automation_rule(uuid) to authenticated;
grant execute on function public.pause_automation_rule(uuid) to authenticated;

create table public.automation_runs (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null,
  rule_id uuid not null,
  trigger_event_id uuid,
  idempotency_key text not null
    check (char_length(idempotency_key) between 8 and 180
      and idempotency_key ~ '^[A-Za-z0-9:_-]+$'),
  action_code text not null
    check (action_code ~ '^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*){1,4}$'),
  status text not null default 'queued'
    check (status in ('queued','awaiting_approval','running','succeeded','failed','cancelled','dead_letter')),
  attempts integer not null default 0 check (attempts >= 0 and attempts <= 20),
  requested_by uuid references public.profiles(id) on delete set null,
  approved_by uuid references public.profiles(id) on delete set null,
  approved_at timestamptz,
  started_at timestamptz,
  completed_at timestamptz,
  result_code text
    check (result_code is null or result_code ~ '^[A-Z0-9_]{1,64}$'),
  error_code text
    check (error_code is null or error_code ~ '^[A-Z0-9_]{1,64}$'),
  created_at timestamptz not null default now(),
  unique(org_id,rule_id,idempotency_key),
  foreign key(org_id,rule_id)
    references public.automation_rules(org_id,id) on delete restrict,
  foreign key(org_id,trigger_event_id)
    references public.integration_outbox(org_id,id) on delete restrict,
  check ((approved_by is null and approved_at is null)
    or (approved_by is not null and approved_at is not null)),
  check ((status in ('succeeded','failed','cancelled','dead_letter') and completed_at is not null)
    or (status not in ('succeeded','failed','cancelled','dead_letter') and completed_at is null)),
  check (status <> 'running' or started_at is not null)
);

create index automation_runs_org_created_idx
  on public.automation_runs(org_id,created_at desc);
create index automation_runs_pending_idx
  on public.automation_runs(status,created_at)
  where status in ('queued','awaiting_approval','running','failed');

alter table public.automation_runs enable row level security;
revoke all on public.automation_runs from public,anon,authenticated;
grant select on public.automation_runs to authenticated;
grant all on public.automation_runs to service_role;

create policy automation_runs_read_member
on public.automation_runs for select to authenticated
using (private.is_org_member(org_id));

commit;
