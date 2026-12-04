-- End-to-end Sales -> Finance event consumer contract.
-- Runs only in the disposable PostgreSQL CI database.
begin;

insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at,raw_app_meta_data,raw_user_meta_data) values
 ('71000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','slice-owner@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"Slice Owner"}'),
 ('72000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','slice-sales@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"Slice Sales"}');

insert into public.organizations(id,name,slug,created_by) values
 ('aaaaaaaa-7100-7100-8100-000000000001','Sales Finance Slice','sales-finance-slice','71000000-0000-4000-8000-000000000001');

-- A tenant created after migration 0006 must not grant sensitive Finance approval to managers.
insert into public.organizations(id,name,slug,created_by) values
 ('bbbbbbbb-7100-7100-8100-000000000002','New Tenant RBAC Check','new-tenant-rbac-check','71000000-0000-4000-8000-000000000001');

do $tenant_manager$
begin
 if exists (
  select 1
  from public.organization_roles r
  join public.role_permissions rp on rp.org_id=r.org_id and rp.role_id=r.id
  where r.org_id='bbbbbbbb-7100-7100-8100-000000000002'
    and r.code='manager'
    and rp.permission_code='finance.invoice_drafts.approve'
 ) then
  raise exception 'A newly provisioned manager must not approve Finance invoice drafts';
 end if;
end $tenant_manager$;

insert into public.organization_modules(org_id,module_code,is_enabled,enabled_by,enabled_at) values
 ('aaaaaaaa-7100-7100-8100-000000000001','crm',true,'71000000-0000-4000-8000-000000000001',now()),
 ('aaaaaaaa-7100-7100-8100-000000000001','sales',true,'71000000-0000-4000-8000-000000000001',now()),
 ('aaaaaaaa-7100-7100-8100-000000000001','finance',true,'71000000-0000-4000-8000-000000000001',now());

insert into public.organization_memberships(org_id,user_id,role) values
 ('aaaaaaaa-7100-7100-8100-000000000001','71000000-0000-4000-8000-000000000001','owner'),
 ('aaaaaaaa-7100-7100-8100-000000000001','72000000-0000-4000-8000-000000000002','sales');

insert into public.module_event_subscriptions(org_id,subscriber_module,event_type,created_by)
values ('aaaaaaaa-7100-7100-8100-000000000001','finance','sales.deal.won',
 '71000000-0000-4000-8000-000000000001');

-- Source lead required by the tenant-scoped Sales source reference added in migration 0007.
insert into public.leads(
 id,org_id,full_name,phone,status,created_by,updated_by
) values (
 '73000000-0000-4000-8000-000000000003',
 'aaaaaaaa-7100-7100-8100-000000000001',
 'CRM Customer',
 '+243000000001',
 'new',
 '71000000-0000-4000-8000-000000000001',
 '71000000-0000-4000-8000-000000000001'
);

set local role service_role;
do $$
declare
 v_deal_id uuid;
 v_event_id uuid;
 v_delivery_id uuid;
 v_lock_token uuid;
 v_draft_count integer;
 v_processed boolean;
begin
 insert into public.sales_deals(
  org_id,source_lead_id,customer_reference,title,amount,currency,created_by
 ) values (
  'aaaaaaaa-7100-7100-8100-000000000001',
  '73000000-0000-4000-8000-000000000003',
  'CRM-CUSTOMER-73000000','Licence annuelle',1200,'USD',
  '71000000-0000-4000-8000-000000000001'
 ) returning id into v_deal_id;

 update public.sales_deals set status='won'
 where org_id='aaaaaaaa-7100-7100-8100-000000000001' and id=v_deal_id;

 select id into v_event_id from public.integration_outbox
 where org_id='aaaaaaaa-7100-7100-8100-000000000001'
   and event_type='sales.deal.won' and aggregate_id=v_deal_id::text;
 if v_event_id is null then
  raise exception 'Winning a deal must atomically emit sales.deal.won';
 end if;

 select delivery_id,lock_token into v_delivery_id,v_lock_token
 from public.claim_module_event_deliveries(10,300)
 where event_id=v_event_id and subscriber_module='finance';
 if v_delivery_id is null or v_lock_token is null then
  raise exception 'Enabled Finance subscription must receive a leased delivery';
 end if;

 v_processed := public.consume_sales_deal_won(v_delivery_id,v_lock_token);
 if not v_processed then
  raise exception 'Current Finance lease should be consumed';
 end if;

 select count(*) into v_draft_count from public.finance_invoice_drafts
 where org_id='aaaaaaaa-7100-7100-8100-000000000001'
   and source_event_id=v_event_id and deal_id=v_deal_id
   and customer_reference='CRM-CUSTOMER-73000000'
   and amount=1200 and currency='USD' and status='pending_review';
 if v_draft_count <> 1 then
  raise exception 'Consumer must create exactly one pending invoice draft';
 end if;

 if public.consume_sales_deal_won(v_delivery_id,v_lock_token) then
  raise exception 'A stale or already acknowledged lease must not be consumed twice';
 end if;

 begin
  update public.sales_deals set status='open'
  where org_id='aaaaaaaa-7100-7100-8100-000000000001' and id=v_deal_id;
  raise exception 'Won deals must not be reopened';
 exception when check_violation then null;
 end;
end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub','72000000-0000-4000-8000-000000000002',true);
do $$
begin
 if private.has_permission('aaaaaaaa-7100-7100-8100-000000000001','finance.invoice_drafts.read') then
  raise exception 'Sales role must not inherit Finance draft access';
 end if;
 if has_function_privilege(current_user,'public.consume_sales_deal_won(uuid,uuid)','EXECUTE') then
  raise exception 'Browser roles must not execute the Finance consumer';
 end if;
 end $$;
reset role;

set local role authenticated;
select set_config('request.jwt.claim.sub','71000000-0000-4000-8000-000000000001',true);
do $finance_review$
declare
 v_draft_id uuid;
 v_deal_id uuid;
begin
 if has_column_privilege(current_user,'public.finance_invoice_drafts','amount','UPDATE')
    or has_column_privilege(current_user,'public.finance_invoice_drafts','currency','UPDATE')
    or has_column_privilege(current_user,'public.finance_invoice_drafts','deal_id','UPDATE') then
  raise exception 'Finance approver must not have UPDATE rights on financial source fields';
 end if;

 select id into v_draft_id
 from public.finance_invoice_drafts
 where org_id='aaaaaaaa-7100-7100-8100-000000000001'
 limit 1;

 begin
  update public.finance_invoice_drafts
  set amount=1,status='approved',reviewed_by=auth.uid(),reviewed_at=now()
  where id=v_draft_id;
  raise exception 'Approver must not alter the amount while approving a draft';
 exception when insufficient_privilege then null;
 end;

 select id into v_deal_id
 from public.sales_deals
 where org_id='aaaaaaaa-7100-7100-8100-000000000001'
 limit 1;

 begin
  update public.sales_deals set amount=1300
  where org_id='aaaaaaaa-7100-7100-8100-000000000001' and id=v_deal_id;
  raise exception 'A won deal must not be rewritten after closure';
 exception when check_violation then null;
 end;

 if not exists (
  select 1 from pg_constraint
  where conrelid='public.finance_invoice_drafts'::regclass
    and contype='f'
    and pg_get_constraintdef(oid) like '%FOREIGN KEY (org_id, deal_id)%'
 ) then
  raise exception 'Finance draft must have a tenant-scoped foreign key to Sales deal';
 end if;
end $finance_review$;
reset role;
rollback;
