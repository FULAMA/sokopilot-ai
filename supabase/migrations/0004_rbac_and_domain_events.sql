begin;
create table if not exists public.permission_catalog (
 code text primary key check (code ~ '^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*$'),
 module_code text not null references public.business_modules(code) on delete restrict,
 resource text not null check (char_length(resource) between 2 and 80),
 action text not null check (char_length(action) between 2 and 40),
 description text not null default '',
 is_sensitive boolean not null default false,
 created_at timestamptz not null default now(),
 unique(module_code,resource,action)
);
create table if not exists public.organization_roles (
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null references public.organizations(id) on delete cascade,
 code text not null check (code ~ '^[a-z][a-z0-9_]{1,63}$'),
 name text not null check (char_length(trim(name)) between 2 and 100),
 description text not null default '',
 is_system boolean not null default false,
 is_active boolean not null default true,
 created_by uuid references public.profiles(id) on delete set null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(org_id,id), unique(org_id,code)
);
create table if not exists public.role_permissions (
 org_id uuid not null, role_id uuid not null,
 permission_code text not null references public.permission_catalog(code) on delete restrict,
 granted_by uuid references public.profiles(id) on delete set null,
 granted_at timestamptz not null default now(),
 primary key(org_id,role_id,permission_code),
 foreign key(org_id,role_id) references public.organization_roles(org_id,id) on delete cascade
);
create table if not exists public.membership_roles (
 org_id uuid not null, user_id uuid not null, role_id uuid not null,
 assigned_by uuid references public.profiles(id) on delete set null,
 assigned_at timestamptz not null default now(),
 primary key(org_id,user_id,role_id),
 foreign key(org_id,user_id) references public.organization_memberships(org_id,user_id) on delete cascade,
 foreign key(org_id,role_id) references public.organization_roles(org_id,id) on delete cascade
);
create index if not exists idx_org_roles_org_active on public.organization_roles(org_id,is_active);
create index if not exists idx_role_permissions_permission on public.role_permissions(org_id,permission_code);
create index if not exists idx_membership_roles_user on public.membership_roles(org_id,user_id);

insert into public.permission_catalog(code,module_code,resource,action,description,is_sensitive) values
 ('workspace.organization.read','workspace','organization','read','Consulter les paramètres organisationnels',false),
 ('workspace.organization.update','workspace','organization','update','Modifier les paramètres organisationnels',true),
 ('identity.members.read','identity_access','members','read','Consulter les membres',false),
 ('identity.members.manage','identity_access','members','manage','Gérer les membres',true),
 ('identity.roles.read','identity_access','roles','read','Consulter les rôles',false),
 ('identity.roles.manage','identity_access','roles','manage','Gérer les rôles et permissions',true),
 ('crm.leads.read','crm','leads','read','Consulter les prospects',false),
 ('crm.leads.create','crm','leads','create','Créer des prospects',false),
 ('crm.leads.update','crm','leads','update','Modifier les prospects',false),
 ('crm.leads.delete','crm','leads','delete','Supprimer les prospects',true),
 ('sales.offers.read','sales','offers','read','Consulter les offres',false),
 ('sales.offers.manage','sales','offers','manage','Gérer les offres',false),
 ('sales.deals.read','sales','deals','read','Consulter les ventes',false),
 ('sales.deals.manage','sales','deals','manage','Gérer les ventes',false),
 ('marketing.campaigns.read','marketing','campaigns','read','Consulter les campagnes',false),
 ('marketing.campaigns.manage','marketing','campaigns','manage','Gérer les campagnes',false),
 ('finance.payments.read','finance','payments','read','Consulter les paiements',true),
 ('finance.payments.manage','finance','payments','manage','Gérer les paiements',true),
 ('accounting.entries.read','accounting','entries','read','Consulter les écritures comptables',true),
 ('accounting.entries.manage','accounting','entries','manage','Gérer les écritures comptables',true),
 ('inventory.items.read','inventory','items','read','Consulter les articles',false),
 ('inventory.items.manage','inventory','items','manage','Gérer les stocks',true),
 ('human_resources.staff.read','human_resources','staff','read','Consulter les dossiers RH',true),
 ('human_resources.staff.manage','human_resources','staff','manage','Gérer les dossiers RH',true),
 ('training.sessions.read','training','sessions','read','Consulter les formations',false),
 ('training.sessions.manage','training','sessions','manage','Gérer les formations',false),
 ('education.students.read','education_management','students','read','Consulter les apprenants',true),
 ('education.students.manage','education_management','students','manage','Gérer les apprenants',true),
 ('logistics.shipments.read','logistics','shipments','read','Consulter les expéditions',false),
 ('logistics.shipments.manage','logistics','shipments','manage','Gérer les expéditions',false),
 ('projects.tasks.read','projects','tasks','read','Consulter les tâches',false),
 ('projects.tasks.manage','projects','tasks','manage','Gérer les tâches',false),
 ('analytics.reports.read','analytics','reports','read','Consulter les rapports',false),
 ('automations.rules.manage','automations','rules','manage','Gérer les automatisations',true),
 ('integrations.connections.manage','integrations','connections','manage','Gérer les intégrations',true),
 ('compliance.audit.read','compliance','audit','read','Consulter les journaux d audit',true)
on conflict(code) do update set module_code=excluded.module_code,resource=excluded.resource,
 action=excluded.action,description=excluded.description,is_sensitive=excluded.is_sensitive;

insert into public.organization_roles(org_id,code,name,description,is_system)
select o.id,r.code,r.name,r.description,true
from public.organizations o
cross join (values ('owner','Propriétaire','Contrôle complet'),
 ('manager','Gestionnaire','Gestion opérationnelle'),
 ('sales','Commercial','Accès commercial')) as r(code,name,description)
on conflict(org_id,code) do nothing;

insert into public.role_permissions(org_id,role_id,permission_code)
select r.org_id,r.id,p.code from public.organization_roles r cross join public.permission_catalog p
where r.code='owner' on conflict do nothing;
insert into public.role_permissions(org_id,role_id,permission_code)
select r.org_id,r.id,p.code from public.organization_roles r cross join public.permission_catalog p
where r.code='manager' and p.code not in (
 'identity.roles.manage','identity.members.manage','finance.payments.manage',
 'accounting.entries.manage','human_resources.staff.manage','automations.rules.manage',
 'integrations.connections.manage','compliance.audit.read'
) on conflict do nothing;
insert into public.role_permissions(org_id,role_id,permission_code)
select r.org_id,r.id,p.code from public.organization_roles r
join public.permission_catalog p on p.code in (
 'crm.leads.read','crm.leads.create','crm.leads.update',
 'sales.offers.read','sales.deals.read','sales.deals.manage','marketing.campaigns.read'
) where r.code='sales' on conflict do nothing;

insert into public.membership_roles(org_id,user_id,role_id)
select m.org_id,m.user_id,r.id from public.organization_memberships m
join public.organization_roles r on r.org_id=m.org_id and r.code=m.role::text
where m.is_active on conflict do nothing;

create or replace function private.has_permission(p_org_id uuid,p_permission_code text)
returns boolean language sql stable security definer set search_path = ''
as $$
 select auth.uid() is not null and exists (
  select 1 from public.organization_memberships m
  join public.membership_roles mr on mr.org_id=m.org_id and mr.user_id=m.user_id
  join public.organization_roles r on r.org_id=mr.org_id and r.id=mr.role_id and r.is_active
  join public.role_permissions rp on rp.org_id=r.org_id and rp.role_id=r.id
  join public.permission_catalog pc on pc.code=rp.permission_code
  where m.org_id=p_org_id and m.user_id=auth.uid() and m.is_active
    and rp.permission_code=p_permission_code
    and (
      exists(select 1 from public.business_modules bm where bm.code=pc.module_code and bm.is_core and bm.is_active)
      or exists(select 1 from public.organization_modules om
        where om.org_id=p_org_id and om.module_code=pc.module_code and om.is_enabled)
    )
 );
$$;
revoke all on function private.has_permission(uuid,text) from public,anon;
grant execute on function private.has_permission(uuid,text) to authenticated;

alter table public.permission_catalog enable row level security;
alter table public.organization_roles enable row level security;
alter table public.role_permissions enable row level security;
alter table public.membership_roles enable row level security;
create policy permission_catalog_read on public.permission_catalog for select to authenticated using (true);
create policy organization_roles_read_member on public.organization_roles for select to authenticated
 using (private.is_org_member(org_id));
create policy organization_roles_insert_admin on public.organization_roles for insert to authenticated
 with check (not is_system and (created_by is null or created_by=auth.uid())
 and private.has_org_role(org_id,array['owner','manager']::public.app_role[]));
create policy organization_roles_update_custom_admin on public.organization_roles for update to authenticated
 using (not is_system and private.has_org_role(org_id,array['owner','manager']::public.app_role[]))
 with check (not is_system and private.has_org_role(org_id,array['owner','manager']::public.app_role[]));
create policy organization_roles_delete_custom_admin on public.organization_roles for delete to authenticated
 using (not is_system and private.has_org_role(org_id,array['owner','manager']::public.app_role[]));
create policy role_permissions_read_member on public.role_permissions for select to authenticated
 using (private.is_org_member(org_id));
create policy role_permissions_manage_custom_admin on public.role_permissions for all to authenticated
 using (exists(select 1 from public.organization_roles r where r.org_id=role_permissions.org_id
 and r.id=role_permissions.role_id and not r.is_system)
 and private.has_org_role(org_id,array['owner','manager']::public.app_role[]))
 with check (exists(select 1 from public.organization_roles r where r.org_id=role_permissions.org_id
 and r.id=role_permissions.role_id and not r.is_system)
 and (private.has_org_role(org_id,array['owner']::public.app_role[])
   or (private.has_org_role(org_id,array['manager']::public.app_role[])
     and exists(select 1 from public.permission_catalog p
       where p.code=role_permissions.permission_code and not p.is_sensitive)))
 and (granted_by is null or granted_by=auth.uid()));
create policy membership_roles_read_member on public.membership_roles for select to authenticated
 using (private.is_org_member(org_id));
create policy membership_roles_manage_admin on public.membership_roles for all to authenticated
 using (private.has_org_role(org_id,array['owner']::public.app_role[])
   or (private.has_org_role(org_id,array['manager']::public.app_role[])
     and exists(select 1 from public.organization_roles r where r.org_id=membership_roles.org_id
       and r.id=membership_roles.role_id and r.code<>'owner')
     and not exists(select 1 from public.role_permissions rp
       join public.permission_catalog p on p.code=rp.permission_code
       where rp.org_id=membership_roles.org_id and rp.role_id=membership_roles.role_id and p.is_sensitive)))
 with check ((private.has_org_role(org_id,array['owner']::public.app_role[])
   or (private.has_org_role(org_id,array['manager']::public.app_role[])
     and exists(select 1 from public.organization_roles r where r.org_id=membership_roles.org_id
       and r.id=membership_roles.role_id and r.code<>'owner')
     and not exists(select 1 from public.role_permissions rp
       join public.permission_catalog p on p.code=rp.permission_code
       where rp.org_id=membership_roles.org_id and rp.role_id=membership_roles.role_id and p.is_sensitive)))
 and (assigned_by is null or assigned_by=auth.uid()));
grant select on public.permission_catalog to authenticated;
grant select,insert,update,delete on public.organization_roles,public.role_permissions,public.membership_roles to authenticated;
grant all on public.permission_catalog,public.organization_roles,public.role_permissions,public.membership_roles to service_role;

create table if not exists public.domain_event_catalog (
 event_type text primary key check (event_type ~ '^[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*$'),
 producer_module text not null references public.business_modules(code) on delete restrict,
 description text not null,
 payload_schema jsonb not null default '{}'::jsonb check (jsonb_typeof(payload_schema)='object'),
 is_active boolean not null default true,
 created_at timestamptz not null default now()
);
create table if not exists public.module_event_subscriptions (
 org_id uuid not null references public.organizations(id) on delete cascade,
 subscriber_module text not null references public.business_modules(code) on delete restrict,
 event_type text not null references public.domain_event_catalog(event_type) on delete restrict,
 is_enabled boolean not null default true,
 created_by uuid references public.profiles(id) on delete set null,
 created_at timestamptz not null default now(),
 primary key(org_id,subscriber_module,event_type)
);
create table if not exists public.integration_outbox (
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null references public.organizations(id) on delete restrict,
 event_type text not null references public.domain_event_catalog(event_type) on delete restrict,
 event_version integer not null default 1 check (event_version>0),
 producer_module text not null references public.business_modules(code) on delete restrict,
 aggregate_type text not null check (char_length(aggregate_type) between 2 and 80),
 aggregate_id text not null check (char_length(aggregate_id) between 1 and 120),
 payload jsonb not null check (jsonb_typeof(payload)='object' and not private.jsonb_has_sensitive_key(payload)),
 correlation_id uuid, causation_id uuid,
 idempotency_key text not null check (char_length(idempotency_key) between 8 and 180),
 status text not null default 'pending' check (status in ('pending','processing','processed','failed','dead_letter')),
 attempts integer not null default 0 check (attempts>=0),
 available_at timestamptz not null default now(),
 locked_at timestamptz, lock_token uuid, last_error_code text,
 created_at timestamptz not null default now(), processed_at timestamptz,
 unique(org_id,idempotency_key),
 check ((status='processing' and locked_at is not null and lock_token is not null)
 or (status<>'processing' and lock_token is null))
);
create index if not exists idx_outbox_ready on public.integration_outbox(available_at,created_at)
 where status in ('pending','failed');
create index if not exists idx_outbox_org_created on public.integration_outbox(org_id,created_at desc);
create index if not exists idx_event_subscriptions_event on public.module_event_subscriptions(org_id,event_type,is_enabled);

create or replace function private.guard_outbox_envelope()
returns trigger language plpgsql set search_path = ''
as $$
begin
 if new.id is distinct from old.id or new.org_id is distinct from old.org_id
 or new.event_type is distinct from old.event_type or new.event_version is distinct from old.event_version
 or new.producer_module is distinct from old.producer_module
 or new.aggregate_type is distinct from old.aggregate_type or new.aggregate_id is distinct from old.aggregate_id
 or new.payload is distinct from old.payload or new.correlation_id is distinct from old.correlation_id
 or new.causation_id is distinct from old.causation_id or new.idempotency_key is distinct from old.idempotency_key
 or new.created_at is distinct from old.created_at then
  raise exception 'Outbox event envelope is immutable' using errcode='23514';
 end if;
 return new;
end;
$$;

create or replace function private.validate_outbox_event()
returns trigger language plpgsql set search_path = ''
as $$
declare
 v_producer text;
 v_required jsonb;
 v_missing text;
begin
 select producer_module,payload_schema->'required'
 into v_producer,v_required
 from public.domain_event_catalog
 where event_type=new.event_type and is_active;
 if not found then
  raise exception 'Unknown or inactive domain event type' using errcode='23503';
 end if;
 if v_producer is distinct from new.producer_module then
  raise exception 'Outbox producer does not own this event contract' using errcode='23514';
 end if;
 if not exists(select 1 from public.organization_modules
   where org_id=new.org_id and module_code=new.producer_module and is_enabled) then
  raise exception 'Producer module is not enabled for this organization' using errcode='23514';
 end if;
 if jsonb_typeof(v_required)='array' then
  select string_agg(k,', ') into v_missing
  from jsonb_array_elements_text(v_required) as required_key(k)
  where not (new.payload ? k);
  if v_missing is not null then
   raise exception 'Missing required event payload keys: %',v_missing using errcode='23514';
  end if;
 end if;
 return new;
end;
$$;
create trigger integration_outbox_validate before insert on public.integration_outbox
 for each row execute function private.validate_outbox_event();
revoke all on function private.validate_outbox_event() from public,anon,authenticated;

create trigger integration_outbox_envelope_immutable before update on public.integration_outbox
 for each row execute function private.guard_outbox_envelope();
revoke all on function private.guard_outbox_envelope() from public,anon,authenticated;
grant usage on schema private to service_role;
grant execute on function private.jsonb_has_sensitive_key(jsonb) to service_role;

alter table public.domain_event_catalog enable row level security;
alter table public.module_event_subscriptions enable row level security;
alter table public.integration_outbox enable row level security;
create policy domain_event_catalog_read on public.domain_event_catalog for select to authenticated using (is_active);
create policy module_event_subscriptions_read_member on public.module_event_subscriptions for select to authenticated
 using (private.is_org_member(org_id));
create policy module_event_subscriptions_manage_admin on public.module_event_subscriptions for all to authenticated
 using (private.has_org_role(org_id,array['owner','manager']::public.app_role[]))
 with check (private.has_org_role(org_id,array['owner','manager']::public.app_role[])
 and (created_by is null or created_by=auth.uid())
 and exists(select 1 from public.organization_modules om
  where om.org_id=module_event_subscriptions.org_id
  and om.module_code=module_event_subscriptions.subscriber_module and om.is_enabled)
 and exists(select 1 from public.domain_event_catalog ec
  join public.organization_modules producer on producer.org_id=module_event_subscriptions.org_id
   and producer.module_code=ec.producer_module and producer.is_enabled
  where ec.event_type=module_event_subscriptions.event_type and ec.is_active));
grant select on public.domain_event_catalog to authenticated;
grant select,insert,update,delete on public.module_event_subscriptions to authenticated;
grant all on public.domain_event_catalog,module_event_subscriptions,integration_outbox to service_role;
revoke all on public.integration_outbox from public,anon,authenticated;

insert into public.domain_event_catalog(event_type,producer_module,description,payload_schema) values
 ('crm.lead.created','crm','Un prospect a été créé','{"required":["lead_id","created_at"],"optional":["source","owner_user_id"]}'),
 ('crm.lead.qualified','crm','Un prospect a été qualifié','{"required":["lead_id","qualified_at"],"optional":["estimated_value","currency"]}'),
 ('sales.deal.won','sales','Une vente a été conclue','{"required":["deal_id","lead_id","amount","currency","closed_at"],"optional":["offer_id","customer_id"]}'),
 ('sales.invoice.requested','sales','Une demande de facturation est disponible','{"required":["deal_id","amount","currency","customer_reference"],"optional":["due_date"]}'),
 ('finance.payment.received','finance','Un paiement a été enregistré','{"required":["payment_id","amount","currency","paid_at"],"optional":["invoice_id","method"]}'),
 ('inventory.stock.low','inventory','Un seuil de stock a été atteint','{"required":["item_id","available_quantity","threshold"],"optional":["warehouse_id"]}'),
 ('education.student.enrolled','education_management','Un apprenant a été inscrit','{"required":["student_id","program_id","enrolled_at"],"optional":["cohort_id"]}'),
 ('training.session.completed','training','Une session de formation est terminée','{"required":["session_id","completed_at"],"optional":["trainer_id","participant_count"]}'),
 ('human_resources.employee.created','human_resources','Un dossier employé a été créé','{"required":["employee_id","created_at"],"optional":["department"]}'),
 ('customer_support.ticket.opened','customer_support','Un ticket de support a été ouvert','{"required":["ticket_id","opened_at"],"optional":["priority","customer_id"]}'),
 ('logistics.shipment.dispatched','logistics','Une expédition a été envoyée','{"required":["shipment_id","dispatched_at"],"optional":["destination","carrier"]}')
on conflict(event_type) do update set producer_module=excluded.producer_module,
 description=excluded.description,payload_schema=excluded.payload_schema;

create or replace function private.provision_organization_security_roles()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
 insert into public.organization_roles(org_id,code,name,description,is_system) values
  (new.id,'owner','Propriétaire','Contrôle complet',true),
  (new.id,'manager','Gestionnaire','Gestion opérationnelle',true),
  (new.id,'sales','Commercial','Accès commercial',true)
 on conflict(org_id,code) do nothing;
 insert into public.role_permissions(org_id,role_id,permission_code)
 select r.org_id,r.id,p.code from public.organization_roles r cross join public.permission_catalog p
 where r.org_id=new.id and r.code='owner' on conflict do nothing;
 insert into public.role_permissions(org_id,role_id,permission_code)
 select r.org_id,r.id,p.code from public.organization_roles r cross join public.permission_catalog p
 where r.org_id=new.id and r.code='manager'
 and p.code not in ('identity.roles.manage','identity.members.manage','finance.payments.manage',
 'accounting.entries.manage','human_resources.staff.manage','automations.rules.manage',
 'integrations.connections.manage','compliance.audit.read') on conflict do nothing;
 insert into public.role_permissions(org_id,role_id,permission_code)
 select r.org_id,r.id,p.code from public.organization_roles r
 join public.permission_catalog p on p.code in ('crm.leads.read','crm.leads.create','crm.leads.update',
 'sales.offers.read','sales.deals.read','sales.deals.manage','marketing.campaigns.read')
 where r.org_id=new.id and r.code='sales' on conflict do nothing;
 return new;
end;
$$;

create or replace function private.sync_membership_security_role()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
 if tg_op='UPDATE' and (new.org_id is distinct from old.org_id or new.user_id is distinct from old.user_id) then
  raise exception 'Membership identity is immutable' using errcode='23514';
 end if;
 if not new.is_active then
  delete from public.membership_roles where org_id=new.org_id and user_id=new.user_id
   and role_id in (select id from public.organization_roles where org_id=new.org_id and is_system);
  return new;
 end if;
 delete from public.membership_roles mr using public.organization_roles r
 where mr.org_id=new.org_id and mr.user_id=new.user_id
 and r.org_id=mr.org_id and r.id=mr.role_id and r.is_system and r.code<>new.role::text;
 insert into public.membership_roles(org_id,user_id,role_id)
 select new.org_id,new.user_id,r.id from public.organization_roles r
 where r.org_id=new.org_id and r.code=new.role::text on conflict do nothing;
 return new;
end;
$$;

drop trigger if exists provision_org_security_roles on public.organizations;
create trigger provision_org_security_roles after insert on public.organizations
 for each row execute function private.provision_organization_security_roles();
drop trigger if exists sync_membership_security_role on public.organization_memberships;
create trigger sync_membership_security_role after insert or update of role,is_active
 on public.organization_memberships for each row execute function private.sync_membership_security_role();
revoke all on function private.provision_organization_security_roles() from public,anon,authenticated;
revoke all on function private.sync_membership_security_role() from public,anon,authenticated;

commit;
