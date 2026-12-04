-- First governed CRM automation executor: create an internal follow-up task only.
-- No email, WhatsApp, external integration, lead mutation, or financial side effect.
begin;

alter table public.automation_runs
  add constraint automation_runs_org_id_id_key unique(org_id,id);

alter table public.follow_up_tasks
  add column source_automation_run_id uuid;

alter table public.follow_up_tasks
  add constraint follow_up_tasks_source_automation_run_fk
  foreign key(org_id,source_automation_run_id)
  references public.automation_runs(org_id,id) on delete restrict;

create unique index follow_up_tasks_org_automation_run_uidx
  on public.follow_up_tasks(org_id,source_automation_run_id)
  where source_automation_run_id is not null;

-- Publish a new immutable catalog version only after the executor is introduced.
insert into public.automation_action_catalog(
  action_code,action_version,owner_module,required_permission_code,
  risk_level,is_reversible,approval_mode,availability,description
) values (
  'crm.create_follow_up_draft',2,'crm','crm.leads.update',
  'low',true,'none','available',
  'Créer une tâche interne de relance CRM sans envoyer de communication'
)
on conflict(action_code,action_version) do nothing;

create or replace function private.member_has_permission(
  p_org_id uuid,
  p_user_id uuid,
  p_permission_code text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user_id is not null and exists (
    select 1
    from public.organization_memberships m
    join public.membership_roles mr
      on mr.org_id=m.org_id and mr.user_id=m.user_id
    join public.organization_roles r
      on r.org_id=mr.org_id and r.id=mr.role_id and r.is_active
    join public.role_permissions rp
      on rp.org_id=r.org_id and rp.role_id=r.id
    join public.permission_catalog pc on pc.code=rp.permission_code
    where m.org_id=p_org_id
      and m.user_id=p_user_id
      and m.is_active
      and rp.permission_code=p_permission_code
      and (
        exists (
          select 1 from public.business_modules bm
          where bm.code=pc.module_code and bm.is_core and bm.is_active
        )
        or exists (
          select 1 from public.organization_modules om
          where om.org_id=p_org_id
            and om.module_code=pc.module_code and om.is_enabled
        )
      )
  );
$$;

revoke all on function private.member_has_permission(uuid,uuid,text)
  from public,anon,authenticated;
grant execute on function private.member_has_permission(uuid,uuid,text)
  to service_role;

-- CRM owns the task table and its write rules. Automations invokes this narrow,
-- allowlisted contract rather than reading or writing CRM tables itself.
create or replace function public.crm_create_follow_up_draft(
  p_org_id uuid,
  p_lead_id uuid,
  p_automation_run_id uuid,
  p_approved_by uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_task_id uuid;
  v_lead_owner uuid;
  v_lead_status public.lead_status;
  v_opted_out boolean;
begin
  if not exists (
    select 1 from public.automation_runs ar
    where ar.org_id=p_org_id
      and ar.id=p_automation_run_id
      and ar.action_code='crm.create_follow_up_draft'
      and ar.status='running'
  ) then
    raise exception 'Automation run is not authorized for CRM follow-up creation'
      using errcode='42501';
  end if;

  if not exists (
    select 1 from public.organization_modules om
    where om.org_id=p_org_id and om.module_code='crm' and om.is_enabled
  ) then
    raise exception 'CRM module is not enabled' using errcode='23514';
  end if;

  if not private.member_has_permission(p_org_id,p_approved_by,'crm.leads.update') then
    raise exception 'Approver no longer has CRM follow-up permission'
      using errcode='42501';
  end if;

  select l.owner_user_id,l.status,l.opted_out
    into v_lead_owner,v_lead_status,v_opted_out
  from public.leads l
  where l.org_id=p_org_id and l.id=p_lead_id
  for share;

  if not found or v_lead_status not in ('qualified','proposal') or v_opted_out then
    return null;
  end if;

  insert into public.follow_up_tasks(
    org_id,lead_id,assigned_to,title,channel,status,due_at,
    message_draft,created_by,source_automation_run_id
  ) values (
    p_org_id,p_lead_id,v_lead_owner,
    'Préparer une relance du prospect',
    'other','todo',clock_timestamp()+interval '1 day',
    null,p_approved_by,p_automation_run_id
  )
  on conflict(org_id,source_automation_run_id)
    where source_automation_run_id is not null
  do nothing
  returning id into v_task_id;

  if v_task_id is null then
    select id into v_task_id
    from public.follow_up_tasks
    where org_id=p_org_id
      and source_automation_run_id=p_automation_run_id;
  end if;

  return v_task_id;
end;
$$;

revoke all on function public.crm_create_follow_up_draft(uuid,uuid,uuid,uuid)
  from public,anon,authenticated;
grant execute on function public.crm_create_follow_up_draft(uuid,uuid,uuid,uuid)
  to service_role;

-- The orchestrator consumes the event and commits run history, CRM task and
-- delivery acknowledgement in one PostgreSQL transaction.
create or replace function public.consume_automation_crm_lead_qualified(
  p_delivery_id uuid,
  p_lock_token uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_org_id uuid;
  v_event_id uuid;
  v_payload jsonb;
  v_lead_id uuid;
  v_lead_status public.lead_status;
  v_opted_out boolean;
  v_rule record;
  v_run_id uuid;
  v_task_id uuid;
  v_idempotency_key text;
begin
  select d.org_id,d.event_id,o.payload
    into v_org_id,v_event_id,v_payload
  from public.module_event_deliveries d
  join public.integration_outbox o
    on o.org_id=d.org_id and o.id=d.event_id
  where d.id=p_delivery_id
    and d.subscriber_module='automations'
    and d.status='processing'
    and d.lock_token=p_lock_token
    and o.event_type='crm.lead.qualified'
    and o.event_version=1
  for update of d;

  if not found then
    return false;
  end if;

  if not exists (
    select 1 from public.organization_modules
    where org_id=v_org_id and module_code='automations' and is_enabled
  ) or not exists (
    select 1 from public.organization_modules
    where org_id=v_org_id and module_code='crm' and is_enabled
  ) then
    raise exception 'Required module is disabled' using errcode='23514';
  end if;

  v_lead_id := (v_payload->>'lead_id')::uuid;

  select l.status,l.opted_out
    into v_lead_status,v_opted_out
  from public.leads l
  where l.org_id=v_org_id and l.id=v_lead_id
  for share;

  -- Deleted, stale or opted-out leads are acknowledged without side effects.
  if not found or v_lead_status not in ('qualified','proposal') or v_opted_out then
    update public.module_event_deliveries
    set status='processed',processed_at=clock_timestamp(),
        locked_at=null,lock_token=null,last_error_code=null
    where id=p_delivery_id and status='processing' and lock_token=p_lock_token;
    return found;
  end if;

  for v_rule in
    select r.id,r.created_by,r.approved_by
    from public.automation_rules r
    where r.org_id=v_org_id
      and r.status='active'
      and r.trigger_type='crm.lead.qualified'
      and r.action_type='crm.create_follow_up_draft'
    order by r.created_at,r.id
    for share
  loop
    -- The immutable action definition must be available and its approver must
    -- still be an active member with the required CRM permission.
    if not exists (
      select 1 from public.automation_action_catalog c
      where c.action_code='crm.create_follow_up_draft'
        and c.action_version=2
        and c.owner_module='crm'
        and c.required_permission_code='crm.leads.update'
        and c.risk_level='low'
        and c.is_reversible
        and c.approval_mode='none'
        and c.availability='available'
    ) or not private.member_has_permission(
      v_org_id,v_rule.approved_by,'crm.leads.update'
    ) then
      continue;
    end if;

    v_idempotency_key := 'crm-followup:'||v_rule.id::text||':'||v_event_id::text;

    insert into public.automation_runs(
      org_id,rule_id,trigger_event_id,idempotency_key,action_code,
      status,requested_by,approved_by,approved_at,started_at
    ) values (
      v_org_id,v_rule.id,v_event_id,v_idempotency_key,
      'crm.create_follow_up_draft','running',
      v_rule.created_by,v_rule.approved_by,clock_timestamp(),clock_timestamp()
    )
    on conflict(org_id,rule_id,idempotency_key) do nothing
    returning id into v_run_id;

    -- A previously completed execution is already represented by its run and task.
    if v_run_id is null then
      continue;
    end if;

    v_task_id := public.crm_create_follow_up_draft(
      v_org_id,v_lead_id,v_run_id,v_rule.approved_by
    );

    update public.automation_runs
    set status=case when v_task_id is null then 'cancelled' else 'succeeded' end,
        result_code=case when v_task_id is null then 'NO_LONGER_ELIGIBLE' else 'FOLLOW_UP_CREATED' end,
        completed_at=clock_timestamp()
    where id=v_run_id and org_id=v_org_id and status='running';
  end loop;

  update public.module_event_deliveries
  set status='processed',processed_at=clock_timestamp(),
      locked_at=null,lock_token=null,last_error_code=null
  where id=p_delivery_id and status='processing' and lock_token=p_lock_token;

  return found;
end;
$$;

revoke all on function public.consume_automation_crm_lead_qualified(uuid,uuid)
  from public,anon,authenticated;
grant execute on function public.consume_automation_crm_lead_qualified(uuid,uuid)
  to service_role;

commit;
