-- Versioned allowlist for automation actions. Definitions are immutable:
-- new behavior is introduced by publishing a new action version.
begin;

create table public.automation_action_catalog (
  action_code text not null
    check (action_code ~ '^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*){1,4}$'),
  action_version integer not null check (action_version > 0),
  owner_module text not null references public.business_modules(code) on delete restrict,
  required_permission_code text not null references public.permission_catalog(code) on delete restrict,
  risk_level text not null check (risk_level in ('low','moderate','high','critical')),
  is_reversible boolean not null,
  approval_mode text not null check (approval_mode in ('none','human','dual_control')),
  availability text not null default 'planned'
    check (availability in ('planned','available','deprecated')),
  description text not null check (char_length(trim(description)) between 8 and 500),
  created_at timestamptz not null default now(),
  primary key(action_code,action_version)
);

create index automation_action_catalog_module_idx
  on public.automation_action_catalog(owner_module,availability);

create or replace function private.validate_automation_action_definition()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_permission_module text;
begin
  select module_code into v_permission_module
  from public.permission_catalog
  where code = new.required_permission_code;

  if v_permission_module is null or v_permission_module <> new.owner_module then
    raise exception 'Automation action permission must belong to its owner module'
      using errcode = '23514';
  end if;

  if new.risk_level in ('high','critical') and new.approval_mode = 'none' then
    raise exception 'High-risk actions require human approval'
      using errcode = '23514';
  end if;

  if new.availability = 'available' and new.approval_mode = 'dual_control'
     and new.risk_level = 'critical' then
    raise exception 'Critical dual-control actions require a separately reviewed release'
      using errcode = '23514';
  end if;

  return new;
end;
$$;

create trigger automation_action_definition_validate
before insert or update on public.automation_action_catalog
for each row execute function private.validate_automation_action_definition();

create or replace function private.reject_automation_action_definition_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Automation action definitions are immutable; publish a new version'
    using errcode = '23514';
end;
$$;

create trigger automation_action_definition_immutable
before update or delete on public.automation_action_catalog
for each row execute function private.reject_automation_action_definition_mutation();

alter table public.automation_action_catalog enable row level security;
revoke all on public.automation_action_catalog from public,anon,authenticated;
grant select on public.automation_action_catalog to authenticated;
grant all on public.automation_action_catalog to service_role;

create policy automation_action_catalog_read_authenticated
on public.automation_action_catalog for select to authenticated
using (availability <> 'deprecated');

revoke all on function private.validate_automation_action_definition() from public,anon,authenticated;
revoke all on function private.reject_automation_action_definition_mutation() from public,anon,authenticated;

insert into public.automation_action_catalog
(action_code,action_version,owner_module,required_permission_code,risk_level,is_reversible,approval_mode,availability,description)
values
 ('crm.create_follow_up_draft',1,'crm','crm.leads.update','low',true,'none','planned',
  'Préparer un brouillon de relance CRM sans envoyer de communication'),
 ('crm.assign_lead_owner',1,'crm','crm.leads.update','moderate',true,'human','planned',
  'Affecter un prospect à un membre autorisé de la même organisation'),
 ('sales.create_opportunity_from_qualified_lead',1,'sales','sales.deals.manage','moderate',true,'none','planned',
  'Créer une opportunité à partir d’un prospect qualifié via le contrat CRM'),
 ('finance.create_invoice_draft_from_won_deal',1,'finance','finance.payments.manage','high',true,'human','planned',
  'Préparer un brouillon de facture à partir d’une vente conclue sans émission légale'),
 ('marketing.prepare_campaign_draft',1,'marketing','marketing.campaigns.manage','moderate',true,'human','planned',
  'Préparer un brouillon de campagne sans publication ni envoi'),
 ('inventory.create_replenishment_request',1,'inventory','inventory.items.manage','moderate',true,'human','planned',
  'Préparer une demande de réapprovisionnement sans engager de commande')
on conflict(action_code,action_version) do nothing;

commit;
