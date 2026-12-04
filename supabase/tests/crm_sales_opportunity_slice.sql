-- End-to-end CRM -> Sales conversion contract.
-- Runs only in the disposable PostgreSQL CI database.
begin;

insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at,raw_app_meta_data,raw_user_meta_data)
values (
 '71000000-0000-4000-8000-000000000071',
 '00000000-0000-0000-0000-000000000000',
 'authenticated','authenticated','crm-sales-owner@test.invalid','',
 now(),now(),now(),
 '{"provider":"email","providers":["email"]}',
 '{"full_name":"CRM Sales Owner"}'
);

insert into public.organizations(id,name,slug,created_by)
values (
 'aaaaaaaa-7100-7100-8100-000000000071',
 'CRM Sales Slice',
 'crm-sales-slice',
 '71000000-0000-4000-8000-000000000071'
);

insert into public.organization_modules(org_id,module_code,is_enabled,enabled_by,enabled_at)
values
 ('aaaaaaaa-7100-7100-8100-000000000071','crm',true,'71000000-0000-4000-8000-000000000071',now()),
 ('aaaaaaaa-7100-7100-8100-000000000071','sales',true,'71000000-0000-4000-8000-000000000071',now());

insert into public.organization_memberships(org_id,user_id,role)
values (
 'aaaaaaaa-7100-7100-8100-000000000071',
 '71000000-0000-4000-8000-000000000071',
 'owner'
);

insert into public.module_event_subscriptions(org_id,subscriber_module,event_type,created_by)
values (
 'aaaaaaaa-7100-7100-8100-000000000071',
 'sales',
 'crm.lead.qualified',
 '71000000-0000-4000-8000-000000000071'
);

set local role service_role;
do $$
declare
 v_lead_id uuid;
 v_event_id uuid;
 v_delivery_id uuid;
 v_lock_token uuid;
 v_deal_id uuid;
 v_deal_count integer;
 v_event_count integer;
 v_processed boolean;
 v_payload jsonb;
begin
 insert into public.leads(
  org_id,full_name,company_name,phone,status,estimated_value,currency,created_by,updated_by
 ) values (
  'aaaaaaaa-7100-7100-8100-000000000071',
  'Contact Test',
  'Entreprise Test',
  '+243000000071',
  'new',
  0,
  'USD',
  '71000000-0000-4000-8000-000000000071',
  '71000000-0000-4000-8000-000000000071'
 ) returning id into v_lead_id;

 update public.leads
 set status='qualified'
 where org_id='aaaaaaaa-7100-7100-8100-000000000071' and id=v_lead_id;

 select id,payload into v_event_id,v_payload
 from public.integration_outbox
 where org_id='aaaaaaaa-7100-7100-8100-000000000071'
   and event_type='crm.lead.qualified'
   and aggregate_id=v_lead_id::text;

 if v_event_id is null then
  raise exception 'Qualifying a CRM lead must atomically emit crm.lead.qualified';
 end if;

 if v_payload->>'lead_id' is distinct from v_lead_id::text
    or not (v_payload ? 'qualified_at')
    or v_payload ? 'full_name'
    or v_payload ? 'phone'
    or v_payload ? 'email' then
  raise exception 'CRM event must carry identifiers and qualification metadata only, never PII';
 end if;

 select delivery_id,lock_token into v_delivery_id,v_lock_token
 from public.claim_module_event_deliveries(10,300)
 where event_id=v_event_id and subscriber_module='sales';

 if v_delivery_id is null or v_lock_token is null then
  raise exception 'Enabled Sales subscription must receive a leased CRM delivery';
 end if;

 v_processed := public.consume_crm_lead_qualified(v_delivery_id,v_lock_token);
 if not v_processed then
  raise exception 'Current Sales lease should be consumed';
 end if;

 select id into v_deal_id
 from public.sales_deals
 where org_id='aaaaaaaa-7100-7100-8100-000000000071'
   and source_lead_id=v_lead_id;

 select count(*) into v_deal_count
 from public.sales_deals
 where org_id='aaaaaaaa-7100-7100-8100-000000000071'
   and source_lead_id=v_lead_id
   and amount=0
   and currency='USD'
   and status='open'
   and customer_reference='CRM-'||v_lead_id::text
   and title='Opportunity - Entreprise Test';

 if v_deal_id is null or v_deal_count <> 1 then
  raise exception 'Consumer must create exactly one open opportunity, even when its value is not yet estimated';
 end if;

 if public.consume_crm_lead_qualified(v_delivery_id,v_lock_token) then
  raise exception 'An acknowledged or stale lease must not be consumed twice';
 end if;

 -- A repeated qualification must not create a second event or opportunity.
 update public.leads set status='proposal'
 where org_id='aaaaaaaa-7100-7100-8100-000000000071' and id=v_lead_id;
 update public.leads set status='qualified'
 where org_id='aaaaaaaa-7100-7100-8100-000000000071' and id=v_lead_id;

 select count(*) into v_event_count
 from public.integration_outbox
 where org_id='aaaaaaaa-7100-7100-8100-000000000071'
   and event_type='crm.lead.qualified'
   and aggregate_id=v_lead_id::text;

 if v_event_count <> 1 then
  raise exception 'Repeated qualification must be idempotent per lead';
 end if;

 -- A zero-value opportunity cannot be marked won and sent to Finance.
 begin
  update public.sales_deals set status='won'
  where org_id='aaaaaaaa-7100-7100-8100-000000000071' and id=v_deal_id;
  raise exception 'A won deal must have a positive amount';
 exception when check_violation then
  null;
 end;
  -- Rule B: if a lead becomes lost or won before the worker consumes its
  -- qualification event, acknowledge the stale event without creating Sales work.
  declare
    v_stale_status public.lead_status;
    v_stale_lead_id uuid;
    v_stale_event_id uuid;
    v_stale_delivery_id uuid;
    v_stale_lock_token uuid;
    v_stale_count integer;
    v_delivery_status text;
  begin
    foreach v_stale_status in array array['lost'::public.lead_status,'won'::public.lead_status]
    loop
      insert into public.leads(
        org_id,full_name,company_name,phone,status,estimated_value,currency,created_by,updated_by
      ) values (
        'aaaaaaaa-7100-7100-8100-000000000071',
        'Stale Event Test',
        'Stale Event Company',
        '+243000000072',
        'new',
        0,
        'USD',
        '71000000-0000-4000-8000-000000000071',
        '71000000-0000-4000-8000-000000000071'
      ) returning id into v_stale_lead_id;

      update public.leads set status='qualified'
      where org_id='aaaaaaaa-7100-7100-8100-000000000071' and id=v_stale_lead_id;

      select id into v_stale_event_id
      from public.integration_outbox
      where org_id='aaaaaaaa-7100-7100-8100-000000000071'
        and event_type='crm.lead.qualified'
        and aggregate_id=v_stale_lead_id::text;

      update public.leads set status=v_stale_status
      where org_id='aaaaaaaa-7100-7100-8100-000000000071' and id=v_stale_lead_id;

      select delivery_id,lock_token into v_stale_delivery_id,v_stale_lock_token
      from public.claim_module_event_deliveries(10,300)
      where event_id=v_stale_event_id and subscriber_module='sales';

      if v_stale_delivery_id is null or v_stale_lock_token is null then
        raise exception 'Expected a leased delivery for stale lead status %',v_stale_status;
      end if;

      if not public.consume_crm_lead_qualified(v_stale_delivery_id,v_stale_lock_token) then
        raise exception 'Stale qualification event should be acknowledged for status %',v_stale_status;
      end if;

      select count(*) into v_stale_count
      from public.sales_deals
      where org_id='aaaaaaaa-7100-7100-8100-000000000071'
        and source_lead_id=v_stale_lead_id;

      select status into v_delivery_status
      from public.module_event_deliveries where id=v_stale_delivery_id;

      if v_stale_count <> 0 or v_delivery_status <> 'processed' then
        raise exception 'Stale % lead must create no opportunity and be acknowledged',v_stale_status;
      end if;
    end loop;
  end;
end $;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000071',true);
do $$
begin
 if has_function_privilege(current_user,'public.consume_crm_lead_qualified(uuid,uuid)','EXECUTE') then
  raise exception 'Browser roles must not execute the CRM to Sales consumer';
 end if;
end $$;
reset role;

rollback;
