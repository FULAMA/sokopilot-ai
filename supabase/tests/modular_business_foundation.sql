-- Regression tests for modular business catalog and tenant-scoped configuration.
-- Run only against a disposable local Supabase database.
begin;

insert into auth.users (
  id, instance_id, aud, role, email, encrypted_password,
  email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data
) values
  ('41000000-0000-4000-8000-000000000001', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'modular-a-owner@test.invalid', '', now(), now(), now(), '{"provider":"email","providers":["email"]}', '{"full_name":"Modular A Owner"}'),
  ('42000000-0000-4000-8000-000000000002', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'modular-b-owner@test.invalid', '', now(), now(), now(), '{"provider":"email","providers":["email"]}', '{"full_name":"Modular B Owner"}'),
  ('43000000-0000-4000-8000-000000000003', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'modular-a-sales@test.invalid', '', now(), now(), now(), '{"provider":"email","providers":["email"]}', '{"full_name":"Modular A Sales"}');

insert into public.organizations (id,name,slug,created_by) values
  ('aaaaaaaa-4100-4100-8100-000000000001','Modular Tenant A','modular-tenant-a','41000000-0000-4000-8000-000000000001'),
  ('bbbbbbbb-4200-4200-8200-000000000002','Modular Tenant B','modular-tenant-b','42000000-0000-4000-8000-000000000002');

insert into public.organization_memberships (org_id,user_id,role) values
  ('aaaaaaaa-4100-4100-8100-000000000001','41000000-0000-4000-8000-000000000001','owner'),
  ('aaaaaaaa-4100-4100-8100-000000000001','43000000-0000-4000-8000-000000000003','sales'),
  ('bbbbbbbb-4200-4200-8200-000000000002','42000000-0000-4000-8000-000000000002','owner');

insert into public.organization_modules (org_id,module_code,is_enabled,enabled_by,enabled_at)
values
  ('aaaaaaaa-4100-4100-8100-000000000001','crm',true,'41000000-0000-4000-8000-000000000001',now()),
  ('bbbbbbbb-4200-4200-8200-000000000002','finance',true,'42000000-0000-4000-8000-000000000002',now());

insert into public.organization_sectors (org_id,sector_code,is_primary,configured_by)
values
  ('aaaaaaaa-4100-4100-8100-000000000001','retail',true,'41000000-0000-4000-8000-000000000001'),
  ('bbbbbbbb-4200-4200-8200-000000000002','education',true,'42000000-0000-4000-8000-000000000002');

insert into public.membership_job_profiles (org_id,user_id,job_profile_code,is_primary,assigned_by)
values
  ('aaaaaaaa-4100-4100-8100-000000000001','43000000-0000-4000-8000-000000000003','sales_representative',true,'41000000-0000-4000-8000-000000000001');

set local role authenticated;
select set_config('request.jwt.claim.sub','43000000-0000-4000-8000-000000000003',true);

do $$
declare
  v_rows integer;
begin
  if (select count(*) from public.organization_modules) <> 1 then
    raise exception 'A tenant member must see only its organization modules';
  end if;
  if exists (
    select 1 from public.organization_modules
    where org_id='bbbbbbbb-4200-4200-8200-000000000002'
  ) then
    raise exception 'Tenant A can see Tenant B module configuration';
  end if;
  if (select count(*) from public.membership_job_profiles) <> 1 then
    raise exception 'A tenant member must see only its organization job assignments';
  end if;
  if not exists (
    select 1 from public.job_profiles where code='sales_representative'
  ) then
    raise exception 'Authenticated members must be able to read the shared job profile catalog';
  end if;

  begin
    insert into public.organization_modules(org_id,module_code,is_enabled,enabled_by,enabled_at)
    values ('bbbbbbbb-4200-4200-8200-000000000002','inventory',true,'43000000-0000-4000-8000-000000000003',now());
    raise exception 'Cross-tenant module activation unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;

  begin
    insert into public.membership_job_profiles(org_id,user_id,job_profile_code,is_primary,assigned_by)
    values ('aaaaaaaa-4100-4100-8100-000000000001','43000000-0000-4000-8000-000000000003','accountant',false,'43000000-0000-4000-8000-000000000003');
    raise exception 'A sales member unexpectedly assigned a job profile';
  exception when insufficient_privilege then null;
  end;

  update public.organization_modules set is_enabled=false
  where org_id='aaaaaaaa-4100-4100-8100-000000000001' and module_code='crm';
  get diagnostics v_rows = row_count;
  if v_rows <> 0 then
    raise exception 'A sales member unexpectedly changed module entitlements';
  end if;
end $$;

rollback;
