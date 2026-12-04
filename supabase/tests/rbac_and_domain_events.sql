-- Covers tenant-scoped permissions, module entitlements, event catalog access and manager escalation guards.
begin;
insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at,raw_app_meta_data,raw_user_meta_data) values
 ('51000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rbac-owner-a@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"RBAC Owner A"}'),
 ('52000000-0000-4000-8000-000000000002','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rbac-owner-b@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"RBAC Owner B"}'),
 ('53000000-0000-4000-8000-000000000003','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rbac-sales-a@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"RBAC Sales A"}'),
 ('54000000-0000-4000-8000-000000000004','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rbac-manager-a@test.invalid','',now(),now(),now(),'{"provider":"email","providers":["email"]}','{"full_name":"RBAC Manager A"}');
insert into public.organizations(id,name,slug,created_by) values
 ('aaaaaaaa-5100-5100-8100-000000000001','RBAC Tenant A','rbac-tenant-a','51000000-0000-4000-8000-000000000001'),
 ('bbbbbbbb-5200-5200-8200-000000000002','RBAC Tenant B','rbac-tenant-b','52000000-0000-4000-8000-000000000002');
insert into public.organization_modules(org_id,module_code,is_enabled,enabled_by,enabled_at) values
 ('aaaaaaaa-5100-5100-8100-000000000001','crm',true,'51000000-0000-4000-8000-000000000001',now());
insert into public.organization_memberships(org_id,user_id,role) values
 ('aaaaaaaa-5100-5100-8100-000000000001','51000000-0000-4000-8000-000000000001','owner'),
 ('aaaaaaaa-5100-5100-8100-000000000001','53000000-0000-4000-8000-000000000003','sales'),
 ('aaaaaaaa-5100-5100-8100-000000000001','54000000-0000-4000-8000-000000000004','manager'),
 ('bbbbbbbb-5200-5200-8200-000000000002','52000000-0000-4000-8000-000000000002','owner');

set local role service_role;
do $rbac_version$
begin
 begin
  insert into public.integration_outbox(
   org_id,event_type,event_version,producer_module,aggregate_type,aggregate_id,payload,idempotency_key
  ) values (
   'aaaaaaaa-5100-5100-8100-000000000001','crm.lead.created',2,'crm','lead','version-2',
   '{"lead_id":"version-2","created_at":"2026-12-04T12:00:00Z"}','rbac-version-2-invalid'
  );
  raise exception 'An unregistered event version must be rejected';
 exception when foreign_key_violation then null;
 end;
end $rbac_version$;
reset role;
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
do $manager_sensitive$
begin
 if exists (
  select 1
  from public.organization_roles r
  join public.role_permissions rp on rp.org_id=r.org_id and rp.role_id=r.id
  join public.permission_catalog p on p.code=rp.permission_code
  where r.org_id='aaaaaaaa-5100-5100-8100-000000000001'
    and r.code='manager' and p.is_sensitive
 ) then
  raise exception 'Default manager role must not receive sensitive permissions';
 end if;
end $manager_sensitive$;
select set_config('request.jwt.claim.sub','54000000-0000-4000-8000-000000000004',true);
do $$
declare v_custom_role uuid;
begin
 insert into public.organization_roles(org_id,code,name,created_by)
 values ('aaaaaaaa-5100-5100-8100-000000000001','limited_auditor','Auditeur limité','54000000-0000-4000-8000-000000000004')
 returning id into v_custom_role;
 begin
  insert into public.role_permissions(org_id,role_id,permission_code,granted_by)
  values ('aaaaaaaa-5100-5100-8100-000000000001',v_custom_role,'finance.payments.manage','54000000-0000-4000-8000-000000000004');
  raise exception 'Manager unexpectedly granted a sensitive permission';
 exception when insufficient_privilege then null;
 end;
 begin
  insert into public.membership_roles(org_id,user_id,role_id,assigned_by)
  select 'aaaaaaaa-5100-5100-8100-000000000001','53000000-0000-4000-8000-000000000003',id,'54000000-0000-4000-8000-000000000004'
  from public.organization_roles where org_id='aaaaaaaa-5100-5100-8100-000000000001' and code='owner';
  raise exception 'Manager unexpectedly assigned the owner role';
 exception when insufficient_privilege then null;
 end;
end $$;
-- Fixtures are rolled back to keep the shared CI database clean.
-- The trigger-backed role bootstrap is exercised by tenant creation below.
-- Outbox validation remains restricted to the server-side worker.
rollback;
