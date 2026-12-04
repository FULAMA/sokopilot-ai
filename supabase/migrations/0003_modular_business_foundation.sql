-- SokoPilot modular business foundation.
-- Additive migration: preserves legacy app_role and existing CRM policies.
-- Apply only through the project's reviewed migration process, never directly to production by assumption.

begin;

create table if not exists public.business_sectors (
  code text primary key check (code ~ '^[a-z][a-z0-9_]{1,63}$'),
  name text not null check (char_length(trim(name)) between 2 and 100),
  description text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.business_modules (
  code text primary key check (code ~ '^[a-z][a-z0-9_]{1,63}$'),
  name text not null check (char_length(trim(name)) between 2 and 100),
  module_group text not null check (module_group in ('core','operations','people','customer','intelligence','platform')),
  description text not null default '',
  is_core boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.sector_modules (
  sector_code text not null references public.business_sectors(code) on delete cascade,
  module_code text not null references public.business_modules(code) on delete cascade,
  recommended boolean not null default true,
  primary key (sector_code,module_code)
);

create table if not exists public.organization_sectors (
  org_id uuid not null references public.organizations(id) on delete cascade,
  sector_code text not null references public.business_sectors(code) on delete restrict,
  is_primary boolean not null default false,
  configured_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  primary key (org_id,sector_code)
);

create unique index if not exists uq_organization_primary_sector
  on public.organization_sectors(org_id) where is_primary;

create table if not exists public.organization_modules (
  org_id uuid not null references public.organizations(id) on delete cascade,
  module_code text not null references public.business_modules(code) on delete restrict,
  is_enabled boolean not null default false,
  settings jsonb not null default '{}'::jsonb
    check (jsonb_typeof(settings) = 'object'),
  enabled_by uuid references public.profiles(id) on delete set null,
  enabled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (org_id,module_code),
  check ((is_enabled = false) or enabled_at is not null)
);

create table if not exists public.job_profiles (
  code text primary key check (code ~ '^[a-z][a-z0-9_]{1,63}$'),
  label text not null check (char_length(trim(label)) between 2 and 120),
  department text not null check (char_length(trim(department)) between 2 and 80),
  description text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.membership_job_profiles (
  org_id uuid not null,
  user_id uuid not null,
  job_profile_code text not null references public.job_profiles(code) on delete restrict,
  is_primary boolean not null default false,
  assigned_by uuid references public.profiles(id) on delete set null,
  assigned_at timestamptz not null default now(),
  primary key (org_id,user_id,job_profile_code),
  foreign key (org_id,user_id)
    references public.organization_memberships(org_id,user_id) on delete cascade
);

create unique index if not exists uq_membership_primary_job_profile
  on public.membership_job_profiles(org_id,user_id) where is_primary;

create index if not exists idx_org_modules_enabled
  on public.organization_modules(org_id,module_code) where is_enabled;
create index if not exists idx_membership_job_profiles_user
  on public.membership_job_profiles(org_id,user_id);

insert into public.business_sectors (code,name,description) values
  ('retail','Commerce et distribution','Magasins, boutiques, grossistes et réseaux de distribution'),
  ('education','Éducation et formation','Écoles, universités, centres de formation et organismes éducatifs'),
  ('healthcare','Santé','Cliniques, cabinets, laboratoires et structures de soins'),
  ('hospitality','Hôtellerie et restauration','Hôtels, restaurants, cafés et services d accueil'),
  ('construction','Bâtiment et construction','Entreprises BTP, bureaux d études et gestion de chantiers'),
  ('professional_services','Services professionnels','Cabinets, consultants, agences et prestataires'),
  ('manufacturing','Industrie et production','Unités de production, ateliers et contrôle qualité'),
  ('logistics_transport','Transport et logistique','Transporteurs, entrepôts, livraison et chaîne logistique'),
  ('finance_insurance','Finance et assurance','Services financiers, microfinance et assurances'),
  ('agriculture','Agriculture et agroalimentaire','Exploitations agricoles, coopératives et transformation'),
  ('nonprofit','Associations et ONG','Associations, fondations et organisations non lucratives'),
  ('public_sector','Secteur public','Administrations et services publics'),
  ('technology','Technologies et numérique','Éditeurs logiciels, ESN et entreprises numériques'),
  ('media','Médias et communication','Médias, studios, production et communication'),
  ('real_estate','Immobilier','Agences, gestion locative et promotion immobilière')
on conflict (code) do update set name=excluded.name, description=excluded.description;

insert into public.business_modules (code,name,module_group,description,is_core) values
  ('workspace','Espace de travail','core','Paramètres, équipes, espaces et configuration organisationnelle',true),
  ('identity_access','Identités et accès','core','Membres, rôles, permissions et contrôle d accès',true),
  ('crm','CRM et relations clients','customer','Prospects, clients, contacts et historique relationnel',false),
  ('sales','Ventes et offres','customer','Devis, offres, commandes et suivi commercial',false),
  ('marketing','Marketing et campagnes','customer','Campagnes, audiences, contenus et attribution',false),
  ('customer_support','Service client','customer','Tickets, demandes, SLA et base de connaissances',false),
  ('finance','Finance et trésorerie','operations','Budgets, caisse, paiements et trésorerie',false),
  ('accounting','Comptabilité','operations','Journaux, écritures, comptes et clôtures comptables',false),
  ('inventory','Stocks et inventaire','operations','Articles, mouvements, dépôts et valorisation',false),
  ('procurement','Achats et fournisseurs','operations','Demandes d achat, commandes et fournisseurs',false),
  ('logistics','Logistique et transport','operations','Expéditions, livraisons, flotte et traçabilité',false),
  ('human_resources','Ressources humaines','people','Dossiers du personnel, contrats, congés et recrutement',false),
  ('payroll','Paie','people','Préparation et suivi de la paie',false),
  ('training','Formation et apprentissage','people','Sessions, inscriptions, parcours et évaluations',false),
  ('education_management','Gestion scolaire','operations','Classes, apprenants, présence, notes et bulletins',false),
  ('projects','Projets et tâches','operations','Planification, affectation, jalons et suivi',false),
  ('documents','Documents et signatures','platform','Documents, modèles, pièces jointes et validations',false),
  ('analytics','Analytique et rapports','intelligence','Indicateurs, tableaux de bord et rapports',false),
  ('automations','Automatisations','intelligence','Règles, déclencheurs, approbations et workflows',false),
  ('integrations','Intégrations','platform','Connecteurs, synchronisation et webhooks',false),
  ('ai_assistant','Assistant IA','intelligence','Assistance contextualisée et agents avec validation humaine',false),
  ('compliance','Conformité et audit','platform','Pistes d audit, politiques et contrôles de conformité',false)
on conflict (code) do update set
  name=excluded.name,module_group=excluded.module_group,
  description=excluded.description,is_core=excluded.is_core;

insert into public.sector_modules (sector_code,module_code,recommended)
select s.code,m.code,true
from public.business_sectors s
cross join public.business_modules m
where m.is_core
   or (s.code='retail' and m.code in ('crm','sales','marketing','finance','accounting','inventory','procurement','customer_support','analytics','automations','integrations','ai_assistant'))
   or (s.code='education' and m.code in ('crm','sales','finance','accounting','human_resources','training','education_management','documents','analytics','automations','integrations','ai_assistant'))
   or (s.code='healthcare' and m.code in ('crm','sales','finance','accounting','inventory','human_resources','documents','analytics','automations','integrations','ai_assistant','compliance'))
   or (s.code='hospitality' and m.code in ('crm','sales','marketing','finance','accounting','inventory','procurement','human_resources','payroll','customer_support','analytics','automations','integrations','ai_assistant'))
   or (s.code='construction' and m.code in ('crm','sales','finance','accounting','procurement','inventory','human_resources','projects','documents','analytics','automations','integrations','ai_assistant'))
   or (s.code='professional_services' and m.code in ('crm','sales','marketing','finance','accounting','human_resources','projects','documents','analytics','automations','integrations','ai_assistant'))
   or (s.code='manufacturing' and m.code in ('crm','sales','finance','accounting','inventory','procurement','logistics','human_resources','payroll','projects','analytics','automations','integrations','ai_assistant','compliance'))
   or (s.code='logistics_transport' and m.code in ('crm','sales','finance','accounting','inventory','procurement','logistics','human_resources','payroll','projects','analytics','automations','integrations','ai_assistant'))
   or (s.code='finance_insurance' and m.code in ('crm','sales','finance','accounting','human_resources','documents','analytics','automations','integrations','ai_assistant','compliance'))
   or (s.code='agriculture' and m.code in ('crm','sales','finance','accounting','inventory','procurement','logistics','human_resources','projects','analytics','automations','integrations','ai_assistant'))
   or (s.code='nonprofit' and m.code in ('crm','sales','finance','accounting','human_resources','projects','documents','analytics','automations','integrations','ai_assistant','compliance'))
   or (s.code='public_sector' and m.code in ('crm','finance','accounting','procurement','human_resources','projects','documents','analytics','automations','integrations','ai_assistant','compliance'))
   or (s.code='technology' and m.code in ('crm','sales','marketing','finance','accounting','human_resources','projects','documents','analytics','automations','integrations','ai_assistant','compliance'))
   or (s.code='media' and m.code in ('crm','sales','marketing','finance','accounting','human_resources','projects','documents','analytics','automations','integrations','ai_assistant'))
   or (s.code='real_estate' and m.code in ('crm','sales','marketing','finance','accounting','documents','projects','analytics','automations','integrations','ai_assistant'))
on conflict (sector_code,module_code) do update set recommended=excluded.recommended;

insert into public.job_profiles (code,label,department,description) values
  ('executive','Direction générale','direction','Pilotage stratégique et décisions organisationnelles'),
  ('operations_manager','Responsable des opérations','operations','Coordination des opérations et de la qualité de service'),
  ('office_manager','Responsable administratif','administration','Gestion administrative et organisation interne'),
  ('sales_manager','Responsable commercial','sales','Pilotage des ventes et des équipes commerciales'),
  ('sales_representative','Commercial','sales','Prospection, négociation et relation commerciale'),
  ('cashier','Caissier / Caissière','finance','Encaissements et opérations de caisse autorisées'),
  ('accountant','Comptable','finance','Comptabilité, rapprochements et clôtures'),
  ('finance_manager','Responsable financier','finance','Budgets, trésorerie et supervision financière'),
  ('marketing_manager','Responsable marketing','marketing','Stratégie marketing et campagnes'),
  ('marketer','Chargé de marketing','marketing','Exécution des campagnes et contenus'),
  ('customer_support_agent','Agent service client','customer_support','Traitement des demandes et réclamations'),
  ('hr_manager','Responsable RH','human_resources','Administration du personnel et ressources humaines'),
  ('recruiter','Recruteur','human_resources','Sourcing, recrutement et entretiens'),
  ('trainer','Formateur','training','Conception et animation de formations'),
  ('teacher','Enseignant','education','Préparation des cours et suivi pédagogique'),
  ('school_principal','Chef d établissement','education','Direction pédagogique et administrative'),
  ('student_advisor','Conseiller pédagogique','education','Accompagnement et orientation des apprenants'),
  ('student','Apprenant / Élève','education','Accès personnel aux parcours et ressources autorisés'),
  ('warehouse_manager','Responsable de stock','inventory','Gestion des stocks et inventaires'),
  ('procurement_officer','Agent des achats','procurement','Consultation fournisseurs et commandes'),
  ('logistics_coordinator','Coordinateur logistique','logistics','Planification des flux et livraisons'),
  ('driver','Chauffeur / Livreur','logistics','Exécution des missions de transport affectées'),
  ('project_manager','Chef de projet','projects','Planification et coordination de projets'),
  ('technician','Technicien','operations','Interventions techniques et maintenance'),
  ('health_practitioner','Professionnel de santé','healthcare','Accès aux fonctions métier de santé autorisées'),
  ('consultant','Consultant','services','Prestations, missions et suivi client'),
  ('content_creator','Créateur de contenu','marketing','Production et gestion de contenus'),
  ('auditor','Auditeur','compliance','Contrôle, vérification et traçabilité'),
  ('it_administrator','Administrateur informatique','it','Administration technique et support'),
  ('data_analyst','Analyste de données','analytics','Analyse, indicateurs et rapports')
on conflict (code) do update set
  label=excluded.label,department=excluded.department,description=excluded.description;

alter table public.organization_sectors enable row level security;
alter table public.organization_modules enable row level security;
alter table public.membership_job_profiles enable row level security;

alter table public.business_sectors enable row level security;
alter table public.business_modules enable row level security;
alter table public.sector_modules enable row level security;
alter table public.job_profiles enable row level security;

create policy business_sectors_read_authenticated on public.business_sectors
  for select to authenticated using (is_active);
create policy business_modules_read_authenticated on public.business_modules
  for select to authenticated using (is_active);
create policy sector_modules_read_authenticated on public.sector_modules
  for select to authenticated using (
    exists (select 1 from public.business_sectors s where s.code=sector_code and s.is_active)
    and exists (select 1 from public.business_modules m where m.code=module_code and m.is_active)
  );
create policy job_profiles_read_authenticated on public.job_profiles
  for select to authenticated using (is_active);

create policy organization_sectors_read_member on public.organization_sectors
  for select to authenticated using (private.is_org_member(org_id));
create policy organization_sectors_manage_owner_manager on public.organization_sectors
  for all to authenticated
  using (private.has_org_role(org_id,array['owner','manager']::public.app_role[]))
  with check (
    private.has_org_role(org_id,array['owner','manager']::public.app_role[])
    and (configured_by is null or configured_by=auth.uid())
  );

create policy organization_modules_read_member on public.organization_modules
  for select to authenticated using (private.is_org_member(org_id));
create policy organization_modules_manage_owner_manager on public.organization_modules
  for all to authenticated
  using (private.has_org_role(org_id,array['owner','manager']::public.app_role[]))
  with check (
    private.has_org_role(org_id,array['owner','manager']::public.app_role[])
    and (enabled_by is null or enabled_by=auth.uid())
  );

create policy membership_job_profiles_read_member on public.membership_job_profiles
  for select to authenticated using (private.is_org_member(org_id));
create policy membership_job_profiles_manage_owner_manager on public.membership_job_profiles
  for all to authenticated
  using (private.has_org_role(org_id,array['owner','manager']::public.app_role[]))
  with check (
    private.has_org_role(org_id,array['owner','manager']::public.app_role[])
    and (assigned_by is null or assigned_by=auth.uid())
  );

grant select on public.business_sectors,public.business_modules,public.sector_modules,public.job_profiles to authenticated;
grant select,insert,update,delete on public.organization_sectors,public.organization_modules,public.membership_job_profiles to authenticated;
grant all on public.business_sectors,public.business_modules,public.sector_modules,public.job_profiles to service_role;
grant all on public.organization_sectors,public.organization_modules,public.membership_job_profiles to service_role;

create trigger set_updated_at before update on public.organization_modules
  for each row execute function private.set_updated_at();

commit;
