-- Versioned allowlist of business actions available to governed automations.
-- Catalog metadata only: no dynamic SQL, URLs, scripts, or user-defined execution handlers.
begin;

create table public.automation_action_catalog (
  action_code text not null
    check (action_code ~ '^[a-z][a-z0-9_]*[.][a-z][a-z0-9_]*([.][a-z][a-z0-9_]*){0,3}$'),
  action_version integer not null default 1 check (action_version > 0),
  owner_module_code text not null
    references public.business_modules(code) on delete restrict,
  required_permission_code text not null
    references public.permission_catalog(code) on delete restrict,
  risk_level text not null
    check (risk_level in ('low','medium','high','critical')),
  is_reversible boolean not null,
  approval_policy text not null
    check (approval_policy in ('not_required','human','dual_control')),
  availability text not null default 'planned'
    check (availability in ('planned','available','disabled')),
  description text not null check (char_length(trim(description)) between 8 and 500),
  created_at timestamptz not null default now(),
  primary key(action_code,action_version),
  check (risk_level not in ('high','critical') or approval_policy in ('human','dual_control')),
  check (risk_level <> 'critical' or approval_policy='dual_control'),
  check (availability <> 'available' or is_reversible or approval_policy in ('human','dual_control'))
);

create index automation_action_catalog_owner_idx
  on public.automation_action_catalog(owner_module_code,availability);

alter table public.automation_action_catalog enable row level security;
revoke all on public.automation_action_catalog from public,anon,authenticated;
grant select on public.automation_action_catalog to authenticated;
grant all on public.automation_action_catalog to service_role;

create policy automation_action_catalog_read
on public.automation_action_catalog for select to authenticated
using (exists (
  select 1 from public.business_modules m
  where m.code=owner_module_code and m.is_active
));

-- Initial catalog entries are intentionally planned: the execution handlers
-- and their integration tests must exist before an action is marked available.
insert into public.automation_action_catalog
(action_code,action_version,owner_module_code,required_permission_code,
 risk_level,is_reversible,approval_policy,availability,description)
values
 ('crm.follow_up.create_draft',1,'crm','crm.leads.create',
  'low',true,'not_required','planned',
  'Préparer un brouillon de suivi CRM sans contacter le prospect'),
 ('sales.offer.create_draft',1,'sales','sales.offers.manage',
  'medium',true,'human','planned',
  'Préparer un brouillon d’offre commerciale sans l’envoyer au client'),
 ('finance.invoice.create_draft',1,'finance','finance.payments.manage',
  'high',true,'human','planned',
  'Préparer un brouillon de facture sans émission fiscale ni engagement'),
 ('marketing.campaign.create_draft',1,'marketing','marketing.campaigns.manage',
  'medium',true,'human','planned',
  'Préparer un brouillon de campagne sans publication ni envoi'),
 ('finance.payment.execute',1,'finance','finance.payments.manage',
  'critical',false,'dual_control','disabled',
  'Exécution d’un paiement soumise à une future politique de double validation')
on conflict(action_code,action_version) do nothing;

commit;
