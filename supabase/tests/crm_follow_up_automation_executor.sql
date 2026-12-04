-- End-to-end governed CRM follow-up automation. Disposable PostgreSQL CI only.
begin;

insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at,raw_app_meta_data,raw_user_meta_data)
values
 ('81000000-0000-4000-8000-000000000081','00000000-0000-0000-0000-000000000000','authenticated','authenticated','crm-auto-owner@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"CRM Automation Owner"}'),
 ('82000000-0000-4000-8000-000000000082','00000000-0000-0000-0000-000000000000','authenticated','authenticated','crm-auto-other@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"Other Tenant Owner"}');

insert into public.organizations(id,name,slug,created_by) values
 ('aaaaaaaa-8100-8100-8100-000000000081','CRM Automation Tenant','crm-automation-tenant','81000000-0000-4000-8000-000000000081'),
 ('bbbbbbbb-8200-8200-8200-000000000082','CRM Automation Other','crm-automation-other','82000000-0000-4000-8000-000000000082');

insert into public.organization_modules(org_id,module_code,is_enabled,enabled_by,enabled_at) values
 ('aaaaaaaa-8100-8100-8100-000000000081','crm',true,'81000000-0000-4000-8000-000000000081',now()),
 ('aaaaaaaa-8100-8100-8100-000000000081','automations',true,'81000000-0000-4000-8000-000000000081',now());

insert into public.organization_memberships(org_id,user_id,role) values
 ('aaaaaaaa-8100-8100-8100-000000000081','81000000-0000-4000-8000-000000000081','owner'),
 ('bbbbbbbb-8200-8200-8200-000000000082','82000000-0000-4000-8000-000000000082','owner');

insert into public.module_event_subscriptions(org_id,subscriber_module,event_type,event_version,created_by)
values ('aaaaaaaa-8100-8100-8100-000000000081','automations','crm.lead.qualified',1,'81000000-0000-4000-8000-000000000081');

set local role authenticated;
select set_config('request.jwt.claim.sub','81000000-0000-4000-8000-000000000081',true);

do $activate_rule$
declare v_rule_id uuid;
begin
  insert into public.automation_rules(
    org_id,name,trigger_type,action_type,status,requires_human_approval,configuration,created_by
  ) values (
    'aaaaaaaa-8100-8100-8100-000000000081',
    'Préparer une relance CRM',
    'crm.lead.qualified',
    'crm.create_follow_up_draft',
    'draft',true,'{}'::jsonb,auth.uid()
  ) returning id into v_rule_id;

  if not public.activate_automation_rule(v_rule_id) then
    raise exception 'Owner must explicitly activate the automation rule';
  end if;
end
$activate_rule$;
reset role;

set local role service_role;
do $execute$
declare
  v_lead_id uuid;
  v_event_id uuid;
  v_delivery_id uuid;
  v_lock_token uuid;
  v_task_count integer;
  v_run_count integer;
  v_delivery_status text;
  v_task_id uuid;
  v_stale_lead_id uuid;
  v_stale_event_id uuid;
  v_stale_delivery_id uuid;
  v_stale_lock_token uuid;
begin
  insert into public.leads(
    org_id,full_name,company_name,phone,status,estimated_value,currency,created_by,updated_by
  ) values (
    'aaaaaaaa-8100-8100-8100-000000000081',
    'Prospect Automation Test','Société Test','+243000000081',
    'new',0,'USD',
    '81000000-0000-4000-8000-000000000081',
    '81000000-0000-4000-8000-000000000081'
  ) returning id into v_lead_id;

  update public.leads set status='qualified'
  where org_id='aaaaaaaa-8100-8100-8100-000000000081' and id=v_lead_id;

  select id into v_event_id from public.integration_outbox
  where org_id='aaaaaaaa-8100-8100-8100-000000000081'
    and event_type='crm.lead.qualified' and aggregate_id=v_lead_id::text;

  select delivery_id,lock_token into v_delivery_id,v_lock_token
  from public.claim_module_event_deliveries(10,300)
  where event_id=v_event_id and subscriber_module='automations';

  if v_delivery_id is null then
    raise exception 'Expected a leased automation delivery';
  end if;

  if not public.consume_automation_crm_lead_qualified(v_delivery_id,v_lock_token) then
    raise exception 'Automation delivery should be consumed';
  end if;

  select count(*) into v_task_count
  from public.follow_up_tasks
  where org_id='aaaaaaaa-8100-8100-8100-000000000081'
    and lead_id=v_lead_id;

  select id into v_task_id
  from public.follow_up_tasks
  where org_id='aaaaaaaa-8100-8100-8100-000000000081'
    and lead_id=v_lead_id;

  if v_task_count <> 1 then
    raise exception 'Expected exactly one internal CRM follow-up task';
  end if;

  if not exists (
    select 1 from public.follow_up_tasks
    where id=v_task_id and status='todo' and channel='other'
      and message_draft is null
      and source_automation_run_id is not null
      and title='Préparer une relance du prospect'
  ) then
    raise exception 'Task must be internal only, unassigned to an external channel and contain no sent message';
  end if;

  select count(*) into v_run_count
  from public.automation_runs
  where org_id='aaaaaaaa-8100-8100-8100-000000000081'
    and action_code='crm.create_follow_up_draft'
    and status='succeeded'
    and trigger_event_id=v_event_id;

  if v_run_count <> 1 then
    raise exception 'Expected one successful, auditable automation run';
  end if;

  select status into v_delivery_status
  from public.module_event_deliveries where id=v_delivery_id;

  if v_delivery_status <> 'processed' then
    raise exception 'Delivery acknowledgement must commit with the CRM task';
  end if;

  -- Replaying an acknowledged lease cannot create a second task.
  if public.consume_automation_crm_lead_qualified(v_delivery_id,v_lock_token) then
    raise exception 'A stale lease must not be consumed twice';
  end if;

  -- Rule B-like stale state: the lead becomes lost before the worker consumes it.
  insert into public.leads(
    org_id,full_name,company_name,phone,status,estimated_value,currency,created_by,updated_by
  ) values (
    'aaaaaaaa-8100-8100-8100-000000000081',
    'Prospect devenu perdu','Société Test','+243000000082',
    'new',0,'USD',
    '81000000-0000-4000-8000-000000000081',
    '81000000-0000-4000-8000-000000000081'
  ) returning id into v_stale_lead_id;

  update public.leads set status='qualified'
  where org_id='aaaaaaaa-8100-8100-8100-000000000081' and id=v_stale_lead_id;

  select id into v_stale_event_id from public.integration_outbox
  where org_id='aaaaaaaa-8100-8100-8100-000000000081'
    and event_type='crm.lead.qualified' and aggregate_id=v_stale_lead_id::text;

  update public.leads set status='lost'
  where org_id='aaaaaaaa-8100-8100-8100-000000000081' and id=v_stale_lead_id;

  select delivery_id,lock_token into v_stale_delivery_id,v_stale_lock_token
  from public.claim_module_event_deliveries(10,300)
  where event_id=v_stale_event_id and subscriber_module='automations';

  if v_stale_delivery_id is null
     or not public.consume_automation_crm_lead_qualified(v_stale_delivery_id,v_stale_lock_token) then
    raise exception 'Stale lead event should be acknowledged safely';
  end if;

  if exists (
    select 1 from public.follow_up_tasks
    where org_id='aaaaaaaa-8100-8100-8100-000000000081'
      and lead_id=v_stale_lead_id
  ) then
    raise exception 'A lost lead must not receive an automated follow-up task';
  end if;
end
$execute$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub','82000000-0000-4000-8000-000000000082',true);
do $tenant_isolation$
begin
  if exists (
    select 1 from public.automation_runs
    where org_id='aaaaaaaa-8100-8100-8100-000000000081'
  ) then
    raise exception 'Automation run history must not cross tenant boundaries';
  end if;
  if has_function_privilege(current_user,'public.consume_automation_crm_lead_qualified(uuid,uuid)','EXECUTE')
     or has_function_privilege(current_user,'public.crm_create_follow_up_draft(uuid,uuid,uuid,uuid)','EXECUTE') then
    raise exception 'Browser roles must not execute trusted automation contracts';
  end if;
end
$tenant_isolation$;
reset role;

rollback;
