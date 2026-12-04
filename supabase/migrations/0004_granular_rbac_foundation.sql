-- SokoPilot granular RBAC foundation.
-- Additive: preserves public.app_role and all existing policies during migration.
begin;

create table if not exists public.permission_catalog (
  code text primary key check (code ~ '^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*$'),
  module_code text not null references public.business_modules(code) on delete restrict,
  resource text not null check (resource ~ '^[a-z][a-z0-9_]*$'),
  action text not null check (action ~ '^[a-z][a-z0-9_]*$'),
  description text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (module_code,resource,action)
);

create table if not exists public.organization_access_roles (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id) on delete cascade,
  code text not null check (code ~ '^[a-z][a-z0-9_]{1,63}$'),
  name text not null check (char_length(trim(name)) between 2 and 100),
  description text not null default '',
  is_system boolean not null default false,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (org_id,id),
  unique (org_id,code),
  check ((is_system and created_by is null) or (not is_system and created_by is not null))
);

create table if not exists public.organization_role_permissions (
  org_id uuid not null,
  role_id uuid not null,
  permission_code text not null references public.permission_catalog(code) on delete restrict,
  granted_by uuid references public.profiles(id) on delete set null,
  granted_at timestamptz not null default now(),
  primary key (org_id,role_id,permission_code),
  foreign key (org_id,role_id)
    references public.organization_access_roles(org_id,id) on delete cascade
);

create table if not exists public.membership_access_roles (
  org_id uuid not null,
  user_id uuid not null,
  role_id uuid not null,
  assigned_by uuid references public.profiles(id) on delete set null,
  assigned_at timestamptz not null default now(),
  primary key (org_id,user_id,role_id),
  foreign key (org_id,user_id)
    references public.organization_memberships(org_id,user_id) on delete cascade,
  foreign key (org_id,role_id)
    references public.organization_access_roles(org_id,id) on delete cascade
);

create index if not exists idx_org_access_roles_org on public.organization_access_roles(org_id);
create index if not exists idx_role_permissions_permission on public.organization_role_permissions(permission_code);
create index if not exists idx_membership_access_roles_user on public.membership_access_roles(org_id,user_id);

-- Every module receives a generic permission family. Modules can add finer-grained
-- resources/actions without changing the authorization model.
insert into public.permission_catalog(code,module_code,resource,action,description)
select m.code || '.module.' || a.action, m.code, 'module', a.action,
       initcap(a.action) || ' access to the ' || m.name || ' module'
from public.business_modules m
cross join (values ('read'),('create'),('update'),('delete'),('approve'),('manage')) as a(action)
on conflict (code) do update set
  module_code=excluded.module_code,resource=excluded.resource,
  action=excluded.action,description=excluded.description;

insert into public.permission_catalog(code,module_code,resource,action,description)
select m.module_code || '.' || r.resource || '.' || a.action,
       m.module_code,r.resource,a.action,
       initcap(a.action) || ' ' || replace(r.resource,'_',' ')
from (values
  ('crm','leads'),('crm','follow_up_tasks'),
  ('sales','offers'),('sales','sales_outcomes'),
  ('marketing','campaigns')
) as r(module_code,resource)
join public.business_modules m on m.code=r.module_code
cross join (values ('read'),('create'),('update'),('delete'),('approve'),('manage')) as a(action)
on conflict (code) do update set
  module_code=excluded.module_code,resource=excluded.resource,
  action=excluded.action,description=excluded.description;

alter table public.permission_catalog enable row level security;
alter table public.organization_access_roles enable row level security;
alter table public.organization_role_permissions enable row level security;
alter table public.membership_access_roles enable row level security;

create policy permission_catalog_read_authenticated on public.permission_catalog
  for select to authenticated using (is_active);

create policy organization_access_roles_read_member on public.organization_access_roles
  for select to authenticated using (private.is_org_member(org_id));
create policy organization_access_roles_manage_owner on public.organization_access_roles
  for all to authenticated
  using (private.has_org_role(org_id,array['owner']::public.app_role[]))
  with check (
    private.has_org_role(org_id,array['owner']::public.app_role[])
    and is_system = false
    and created_by = auth.uid()
  );

create policy organization_role_permissions_read_member on public.organization_role_permissions
  for select to authenticated using (private.is_org_member(org_id));
create policy organization_role_permissions_manage_owner on public.organization_role_permissions
  for all to authenticated
  using (private.has_org_role(org_id,array['owner']::public.app_role[]))
  with check (
    private.has_org_role(org_id,array['owner']::public.app_role[])
    and (granted_by is null or granted_by=auth.uid())
  );

create policy membership_access_roles_read_member on public.membership_access_roles
  for select to authenticated using (private.is_org_member(org_id));
create policy membership_access_roles_manage_owner on public.membership_access_roles
  for all to authenticated
  using (private.has_org_role(org_id,array['owner']::public.app_role[]))
  with check (
    private.has_org_role(org_id,array['owner']::public.app_role[])
    and (assigned_by is null or assigned_by=auth.uid())
  );

grant select on public.permission_catalog to authenticated;
grant select,insert,update,delete on public.organization_access_roles,
  public.organization_role_permissions,public.membership_access_roles to authenticated;
grant all on public.permission_catalog,public.organization_access_roles,
  public.organization_role_permissions,public.membership_access_roles to service_role;

-- The function is the single authorization decision point for new module APIs.
-- An owner bypasses per-role grants, but never the module-enabled check.
create or replace function private.has_permission(
  p_org_id uuid,
  p_permission_code text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select auth.uid() is not null
    and private.is_org_member(p_org_id)
    and exists (
      select 1
      from public.permission_catalog p
      join public.organization_modules om
        on om.org_id=p_org_id and om.module_code=p.module_code and om.is_enabled=true
      where p.code=p_permission_code and p.is_active=true
        and (
          private.has_org_role(p_org_id,array['owner']::public.app_role[])
          or exists (
            select 1
            from public.membership_access_roles mar
            join public.organization_role_permissions rp
              on rp.org_id=mar.org_id and rp.role_id=mar.role_id
            where mar.org_id=p_org_id and mar.user_id=auth.uid()
              and rp.permission_code=p.code
          )
        )
    );
$$;

revoke all on function private.has_permission(uuid,text) from public,anon;
grant execute on function private.has_permission(uuid,text) to authenticated,service_role;

-- Create compatibility roles for legacy manager/sales memberships for every tenant.
create or replace function private.seed_organization_access_roles()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_manager_id uuid;
  v_sales_id uuid;
begin
  insert into public.organization_access_roles(org_id,code,name,description,is_system,created_by)
  values
    (new.id,'legacy_manager','Gestionnaire historique','Permissions compatibles avec le rôle manager historique',true,null),
    (new.id,'legacy_sales','Commercial historique','Permissions compatibles avec le rôle sales historique',true,null)
  on conflict (org_id,code) do nothing;

  select id into v_manager_id from public.organization_access_roles
    where org_id=new.id and code='legacy_manager';
  select id into v_sales_id from public.organization_access_roles
    where org_id=new.id and code='legacy_sales';

  insert into public.organization_role_permissions(org_id,role_id,permission_code)
  select new.id,v_manager_id,p.code
  from public.permission_catalog p
  where p.code in (
    'crm.leads.read','crm.leads.create','crm.leads.update','crm.leads.delete','crm.leads.approve','crm.leads.manage',
    'crm.follow_up_tasks.read','crm.follow_up_tasks.create','crm.follow_up_tasks.update','crm.follow_up_tasks.delete','crm.follow_up_tasks.approve','crm.follow_up_tasks.manage',
    'sales.offers.read','sales.offers.create','sales.offers.update','sales.offers.delete','sales.offers.approve','sales.offers.manage',
    'sales.sales_outcomes.read','sales.sales_outcomes.create','sales.sales_outcomes.update',
    'marketing.campaigns.read','marketing.campaigns.create','marketing.campaigns.update','marketing.campaigns.delete','marketing.campaigns.approve'
  )
  on conflict do nothing;

  insert into public.organization_role_permissions(org_id,role_id,permission_code)
  select new.id,v_sales_id,p.code
  from public.permission_catalog p
  where p.code in (
    'crm.leads.read','crm.leads.create','crm.leads.update',
    'crm.follow_up_tasks.read','crm.follow_up_tasks.create','crm.follow_up_tasks.update',
    'sales.offers.read'
  )
  on conflict do nothing;
  return new;
end;
$$;

drop trigger if exists seed_organization_access_roles on public.organizations;
create trigger seed_organization_access_roles
  after insert on public.organizations
  for each row execute function private.seed_organization_access_roles();

-- Backfill system roles for existing organizations.
do $$
declare r record;
begin
  for r in select id from public.organizations loop
    perform private.seed_organization_access_roles_row(r.id);
  end loop;
end $$;

-- Row helper used by the backfill and organization trigger.
create or replace function private.seed_organization_access_roles_row(p_org_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_manager_id uuid;
  v_sales_id uuid;
begin
  insert into public.organization_access_roles(org_id,code,name,description,is_system,created_by)
  values
    (p_org_id,'legacy_manager','Gestionnaire historique','Permissions compatibles avec le rôle manager historique',true,null),
    (p_org_id,'legacy_sales','Commercial historique','Permissions compatibles avec le rôle sales historique',true,null)
  on conflict (org_id,code) do nothing;
  select id into v_manager_id from public.organization_access_roles where org_id=p_org_id and code='legacy_manager';
  select id into v_sales_id from public.organization_access_roles where org_id=p_org_id and code='legacy_sales';
  insert into public.organization_role_permissions(org_id,role_id,permission_code)
  select p_org_id,v_manager_id,p.code from public.permission_catalog p
  where p.code in (
    'crm.leads.read','crm.leads.create','crm.leads.update','crm.leads.delete','crm.leads.approve','crm.leads.manage',
    'crm.follow_up_tasks.read','crm.follow_up_tasks.create','crm.follow_up_tasks.update','crm.follow_up_tasks.delete','crm.follow_up_tasks.approve','crm.follow_up_tasks.manage',
    'sales.offers.read','sales.offers.create','sales.offers.update','sales.offers.delete','sales.offers.approve','sales.offers.manage',
    'sales.sales_outcomes.read','sales.sales_outcomes.create','sales.sales_outcomes.update',
    'marketing.campaigns.read','marketing.campaigns.create','marketing.campaigns.update','marketing.campaigns.delete','marketing.campaigns.approve'
  ) on conflict do nothing;
  insert into public.organization_role_permissions(org_id,role_id,permission_code)
  select p_org_id,v_sales_id,p.code from public.permission_catalog p
  where p.code in (
    'crm.leads.read','crm.leads.create','crm.leads.update',
    'crm.follow_up_tasks.read','crm.follow_up_tasks.create','crm.follow_up_tasks.update',
    'sales.offers.read'
  ) on conflict do nothing;
end;
$$;

-- Replace trigger function body with the shared row helper.
create or replace function private.seed_organization_access_roles()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  perform private.seed_organization_access_roles_row(new.id);
  return new;
end;
$$;

create or replace function private.sync_legacy_membership_access_role()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role_id uuid;
begin
  delete from public.membership_access_roles mar
  using public.organization_access_roles ar
  where mar.org_id=new.org_id and mar.user_id=new.user_id
    and mar.role_id=ar.id and ar.is_system=true;

  if new.is_active and new.role in ('manager','sales') then
    select id into v_role_id
    from public.organization_access_roles
    where org_id=new.org_id
      and code=case when new.role='manager' then 'legacy_manager' else 'legacy_sales' end;
    if v_role_id is not null then
      insert into public.membership_access_roles(org_id,user_id,role_id,assigned_by)
      values (new.org_id,new.user_id,v_role_id,null)
      on conflict do nothing;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists sync_legacy_membership_access_role on public.organization_memberships;
create trigger sync_legacy_membership_access_role
  after insert or update of role,is_active on public.organization_memberships
  for each row execute function private.sync_legacy_membership_access_role();

-- Backfill compatibility assignments after roles exist.
insert into public.membership_access_roles(org_id,user_id,role_id,assigned_by)
select m.org_id,m.user_id,r.id,null
from public.organization_memberships m
join public.organization_access_roles r
  on r.org_id=m.org_id
 and r.code=case when m.role='manager' then 'legacy_manager' else 'legacy_sales' end
where m.is_active and m.role in ('manager','sales')
on conflict do nothing;

-- Protect system roles from client-side modification/deletion.
create or replace function private.guard_access_role_mutations()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op='DELETE' then
    if old.is_system then
      raise exception 'System access roles cannot be deleted' using errcode='23514';
    end if;
    return old;
  end if;
  if old.is_system or new.is_system or new.org_id is distinct from old.org_id
     or new.code is distinct from old.code or new.created_by is distinct from old.created_by then
    raise exception 'System role identity and protected fields are immutable' using errcode='23514';
  end if;
  return new;
end;
$$;

drop trigger if exists guard_access_role_mutations on public.organization_access_roles;
create trigger guard_access_role_mutations
  before update or delete on public.organization_access_roles
  for each row execute function private.guard_access_role_mutations();

create trigger set_updated_at before update on public.organization_access_roles
  for each row execute function private.set_updated_at();

revoke all on function private.seed_organization_access_roles() from public,anon,authenticated;
revoke all on function private.seed_organization_access_roles_row(uuid) from public,anon,authenticated;
revoke all on function private.sync_legacy_membership_access_role() from public,anon,authenticated;
revoke all on function private.guard_access_role_mutations() from public,anon,authenticated;

commit;
