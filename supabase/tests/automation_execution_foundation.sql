-- Automation rule authorization, explicit activation and tenant-scoped run history.
begin;

insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at,raw_app_meta_data,raw_user_meta_data) values
 ('61000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','automation-owner@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"Automation Owner"}'),
 ('62000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','automation-manager@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"Automation Manager"}'),
 ('63000000-0000-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','automation-sales@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"Automation Sales"}'),
 ('64000000-0000-4000-8000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','automation-other@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"Other Tenant Owner"}');

insert into public.organizations(id,name,slug,created_by) values
 ('aaaaaaaa-6100-6100-8100-000000000001','Automation Tenant A','automation-tenant-a','61000000-0000-4000-8000-000000000001'),
 ('bbbbbbbb-6200-6200-8200-000000000002','Automation Tenant B','automation-tenant-b','64000000-0000-4000-8000-000000000004');

insert into public.organization_modules(org_id,module_code,is_enabled,enabled_by,enabled_at) values
 ('aaaaaaaa-6100-6100-8100-000000000001','automations',true,'61000000-0000-4000-8000-000000000001',now());

insert into public.organization_memberships(org_id,user_id,role) values
 ('aaaaaaaa-6100-6100-8100-000000000001','61000000-0000-4000-8000-000000000001','owner'),
 ('aaaaaaaa-6100-6100-8100-000000000001','62000000-0000-4000-8000-000000000002','manager'),
 ('aaaaaaaa-6100-6100-8100-000000000001','63000000-0000-4000-8000-000000000003','sales'),
 ('bbbbbbbb-6200-6200-8200-000000000002','64000000-0000-4000-8000-000000000004','owner');

set local role authenticated;
select set_config('request.jwt.claim.sub','61000000-0000-4000-8000-000000000001',true);

do $owner_rule$
declare v_rule_id uuid;
begin
  insert into public.automation_rules(
    org_id,name,trigger_type,action_type,status,requires_human_approval,configuration,created_by
  ) values (
    'aaaaaaaa-6100-6100-8100-000000000001',
    'Préparer une relance après qualification',
    'crm.lead.qualified',
    'crm.create_follow_up_draft',
    'draft',
    true,
    '{}'::jsonb,
    auth.uid()
  ) returning id into v_rule_id;

  begin
    update public.automation_rules
    set status='active',approved_by=auth.uid(),approved_at=clock_timestamp()
    where id=v_rule_id;
    raise exception 'Direct status update must not bypass explicit activation';
  exception when insufficient_privilege then null;
  end;

  if not public.activate_automation_rule(v_rule_id) then
    raise exception 'Owner should be able to explicitly activate a rule';
  end if;

  if not exists (
    select 1 from public.automation_rules
    where id=v_rule_id and status='active'
      and approved_by=auth.uid() and approved_at is not null
  ) then
    raise exception 'Activation must record the human approver and timestamp';
  end if;

  if not public.pause_automation_rule(v_rule_id) then
    raise exception 'Owner should be able to pause an active rule';
  end if;
end
$owner_rule$;

select set_config('request.jwt.claim.sub','62000000-0000-4000-8000-000000000002',true);
do $manager_denied$
begin
  if private.has_permission('aaaaaaaa-6100-6100-8100-000000000001','automations.rules.manage') then
    raise exception 'Default manager must not receive sensitive automation permission';
  end if;

  begin
    insert into public.automation_rules(
      org_id,name,trigger_type,action_type,status,requires_human_approval,configuration,created_by
    ) values (
      'aaaaaaaa-6100-6100-8100-000000000001',
      'Manager rule',
      'crm.lead.qualified',
      'crm.create_follow_up_draft',
      'draft',
      true,
      '{}'::jsonb,
      auth.uid()
    );
    raise exception 'Manager unexpectedly created an automation rule';
  exception when insufficient_privilege then null;
  end;
end
$manager_denied$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','61000000-0000-4000-8000-000000000001',true);
select public.activate_automation_rule((
  select id from public.automation_rules
  where org_id='aaaaaaaa-6100-6100-8100-000000000001'
    and name='Préparer une relance après qualification'
));
reset role;
set local role service_role;
insert into public.automation_runs(
  org_id,rule_id,idempotency_key,action_code,status,requested_by
)
select org_id,id,'test-run-0001',action_type,'awaiting_approval',
       '61000000-0000-4000-8000-000000000001'
from public.automation_rules
where org_id='aaaaaaaa-6100-6100-8100-000000000001'
  and name='Préparer une relance après qualification';

do $run_idempotency$
begin
  begin
    insert into public.automation_runs(
      org_id,rule_id,idempotency_key,action_code,status
    )
    select org_id,id,'test-run-0001',action_type,'awaiting_approval'
    from public.automation_rules
    where org_id='aaaaaaaa-6100-6100-8100-000000000001'
      and name='Préparer une relance après qualification';
    raise exception 'Duplicate rule/event idempotency key must be rejected';
  exception when unique_violation then null;
  end;
end
$run_idempotency$;

reset role;
set local role authenticated;
select set_config('request.jwt.claim.sub','63000000-0000-4000-8000-000000000003',true);
do $run_visibility$
begin
  if (select count(*) from public.automation_runs
      where org_id='aaaaaaaa-6100-6100-8100-000000000001') <> 1 then
    raise exception 'Tenant member should read its organization run history';
  end if;
  if has_table_privilege(current_user,'public.automation_runs','INSERT')
     or has_table_privilege(current_user,'public.automation_runs','UPDATE')
     or has_table_privilege(current_user,'public.automation_runs','DELETE') then
    raise exception 'Browser roles must not mutate automation run history';
  end if;
end
$run_visibility$;

select set_config('request.jwt.claim.sub','64000000-0000-4000-8000-000000000004',true);
do $cross_tenant$
begin
  if exists(select 1 from public.automation_runs) then
    raise exception 'Run history must not cross organization boundaries';
  end if;
end
$cross_tenant$;

rollback;
