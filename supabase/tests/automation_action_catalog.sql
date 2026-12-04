-- Versioned automation action allowlist and immutable definition tests.
begin;

do $catalog$
begin
  if (select count(*) from public.automation_action_catalog) < 6 then
    raise exception 'Expected the initial cross-module action catalog';
  end if;

  if not exists (
    select 1 from public.automation_action_catalog
    where action_code='crm.create_follow_up_draft'
      and action_version=1 and owner_module='crm'
      and required_permission_code='crm.leads.update'
      and risk_level='low' and is_reversible
      and approval_mode='none' and availability='planned'
  ) then
    raise exception 'The first low-risk CRM action must be catalogued as planned';
  end if;

  if not exists (
    select 1 from public.automation_action_catalog
    where action_code='finance.create_invoice_draft_from_won_deal'
      and risk_level='high' and approval_mode='human'
  ) then
    raise exception 'High-risk finance actions must require human approval';
  end if;

  if has_table_privilege('authenticated','public.automation_action_catalog','INSERT')
     or has_table_privilege('authenticated','public.automation_action_catalog','UPDATE')
     or has_table_privilege('authenticated','public.automation_action_catalog','DELETE') then
    raise exception 'Browser roles must not mutate the global action catalog';
  end if;
end
$catalog$;

do $immutability$
begin
  begin
    update public.automation_action_catalog
    set description='Attempted catalog mutation'
    where action_code='crm.create_follow_up_draft' and action_version=1;
    raise exception 'Action definitions must be immutable';
  exception when check_violation then null;
  end;
end
$immutability$;

rollback;
