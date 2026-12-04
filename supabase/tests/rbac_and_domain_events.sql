begin;
insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at,raw_app_meta_data,raw_user_meta_data) values
 ('51000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rbac-owner-a@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"RBAC Owner A"}'),
 ('52000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rbac-owner-b@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"RBAC Owner B"}'),
 ('53000000-0000-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rbac-sales-a@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"RBAC Sales A"}');
insert into public.organizations(id,name,slug,created_by) values
 ('aaaaaaaa-5100-5100-8100-000000000001','RBAC Tenant A','rbac-tenant-a','51000000-0000-4000-8000-000000000001'),
 ('bbbbbbbb-5200-5200-8200-000000000002','RBAC Tenant B','rbac-tenant-b','52000000-0000-4000-8000-000000000002');
insert into public.organization_memberships(org_id,user_id,role) values
 ('aaaaaaaa-5100-5100-8100-000000000001','51000000-0000-4000-8000-000000000001','owner'),
 ('aaaaaaaa-5100-5100-8100-000000000001','53000000-0000-4000-8000-000000000003','sales'),
 ('bbbbbbbb-5200-5200-8200-000000000002','52000000-0000-4000-8000-000000000002','owner');
set local role authenticated;
select set_config('request.jwt.claim.sub','53000000-0000-4000-8000-000000000003',true);
do $$
begin
 if not private.has_permission('aaaaaaaa-5100-5100-8100-000000000001','crm.leads.read') then
  raise exception 'Sales member should read CRM leads';
 end if;
 if private.has_permission('aaaaaaaa-5100-5100-8100-000000000001','finance.payments.manage') then
  raise exception 'Sales member must not manage finance payments';
 end if;
 if private.has_permission('bbbbbbbb-5200-5200-8200-000000000002','crm.leads.read') then
  raise exception 'Permission check must be tenant-scoped';
 end if;
 if not exists(select 1 from public.domain_event_catalog where event_type='sales.deal.won') then
  raise exception 'Expected sales event contract to exist';
 end if;
 if has_table_privilege(current_user,'public.integration_outbox','SELECT') then
  raise exception 'Browser role must not have SELECT privilege on the integration outbox';
 end if;
end $$;
rollback;
