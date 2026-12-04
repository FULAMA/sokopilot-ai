-- Allowlisted automation action catalog: ownership, permission, risk and visibility.
begin;

do $catalog_contract$
begin
  if (select count(*) from public.automation_action_catalog) < 5 then
    raise exception 'Expected the initial versioned business action catalog';
  end if;

  if not exists (
    select 1 from public.automation_action_catalog
    where action_code='crm.follow_up.create_draft' and action_version=1
      and owner_module_code='crm' and required_permission_code='crm.leads.create'
      and risk_level='low' and is_reversible
      and approval_policy='not_required' and availability='planned'
  ) then
    raise exception 'CRM draft action metadata is incomplete';
  end if;

  if not exists (
    select 1 from public.automation_action_catalog
    where action_code='finance.payment.execute'
      and risk_level='critical' and approval_policy='dual_control'
      and availability='disabled'
  ) then
    raise exception 'Critical payment action must remain disabled and require dual control';
  end if;

  if exists (
    select 1 from public.automation_action_catalog
    where availability='available'
  ) then
    raise exception 'No action may be marked available before a tested server executor exists';
  end if;

  begin
    insert into public.automation_action_catalog
      (action_code,owner_module_code,required_permission_code,risk_level,
       is_reversible,approval_policy,availability,description)
    values
      ('finance.bad_action', 'finance','finance.payments.manage','critical',
       false,'human','planned','Invalid critical action approval policy');
    raise exception 'Critical action without dual control must be rejected';
  exception when check_violation then null;
  end;
end
$catalog_contract$;

set local role authenticated;
select set_config('request.jwt.claim.sub','61000000-0000-4000-8000-000000000001',true);
do $catalog_read_only$
begin
  if not exists(select 1 from public.automation_action_catalog
    where action_code='crm.follow_up.create_draft') then
    raise exception 'Authenticated users should read the action catalog';
  end if;
  if has_table_privilege(current_user,'public.automation_action_catalog','INSERT')
     or has_table_privilege(current_user,'public.automation_action_catalog','UPDATE')
     or has_table_privilege(current_user,'public.automation_action_catalog','DELETE') then
    raise exception 'Browser roles must not mutate the action catalog';
  end if;
end
$catalog_read_only$;

rollback;
