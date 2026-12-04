-- First executable business slice: Sales -> Finance.
-- Additive only. The finance consumer creates a reviewable draft, never a legal invoice.
begin;

insert into public.permission_catalog(code,module_code,resource,action,description,is_sensitive) values
 ('finance.invoice_drafts.read','finance','invoice_drafts','read','Consulter les demandes de brouillon de facture',false),
 ('finance.invoice_drafts.create','finance','invoice_drafts','create','Créer les demandes de brouillon de facture',false),
 ('finance.invoice_drafts.approve','finance','invoice_drafts','approve','Valider ou rejeter un brouillon de facture',true)
on conflict(code) do update set
 module_code=excluded.module_code,resource=excluded.resource,action=excluded.action,
 description=excluded.description,is_sensitive=excluded.is_sensitive;

-- Backfill permissions for organizations and system roles created before this migration.
insert into public.role_permissions(org_id,role_id,permission_code)
select r.org_id,r.id,p.code
from public.organization_roles r
join public.permission_catalog p
  on p.code in ('finance.invoice_drafts.read','finance.invoice_drafts.create')
where r.code in ('owner','manager')
on conflict do nothing;
insert into public.role_permissions(org_id,role_id,permission_code)
select r.org_id,r.id,'finance.invoice_drafts.approve'
from public.organization_roles r
where r.code='owner'
on conflict do nothing;

create table public.sales_deals (
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null references public.organizations(id) on delete cascade,
 source_lead_id uuid,
 customer_reference text not null check (char_length(trim(customer_reference)) between 2 and 120),
 title text not null check (char_length(trim(title)) between 2 and 180),
 amount numeric(14,2) not null check (amount > 0),
 currency public.currency_code not null,
 status text not null default 'open' check (status in ('open','won','lost')),
 won_at timestamptz,
 created_by uuid not null default auth.uid() references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(org_id,id),
 check ((status='won' and won_at is not null) or (status<>'won' and won_at is null))
);
create index sales_deals_org_status_idx on public.sales_deals(org_id,status,created_at desc);

create table public.finance_invoice_drafts (
 id uuid primary key default gen_random_uuid(),
 org_id uuid not null references public.organizations(id) on delete cascade,
 source_event_id uuid not null,
 deal_id uuid not null,
 customer_reference text not null,
 amount numeric(14,2) not null check (amount > 0),
 currency public.currency_code not null,
 status text not null default 'pending_review'
   check (status in ('pending_review','approved','rejected','cancelled')),
 reviewed_by uuid references public.profiles(id) on delete set null,
 reviewed_at timestamptz,
 review_note text,
 created_at timestamptz not null default now(),
 unique(org_id,source_event_id),
 foreign key(org_id,source_event_id)
   references public.integration_outbox(org_id,id) on delete restrict,
 foreign key(org_id,deal_id)
   references public.sales_deals(org_id,id) on delete restrict,
 check ((status='pending_review' and reviewed_by is null and reviewed_at is null)
   or (status<>'pending_review' and reviewed_by is not null and reviewed_at is not null))
);
create index finance_invoice_drafts_org_status_idx
 on public.finance_invoice_drafts(org_id,status,created_at desc);

alter table public.sales_deals enable row level security;
alter table public.finance_invoice_drafts enable row level security;

create policy sales_deals_read_permission on public.sales_deals
 for select to authenticated
 using (private.has_permission(org_id,'sales.deals.read'));
create policy sales_deals_insert_permission on public.sales_deals
 for insert to authenticated
 with check (private.has_permission(org_id,'sales.deals.manage') and created_by=auth.uid());
create policy sales_deals_update_permission on public.sales_deals
 for update to authenticated
 using (private.has_permission(org_id,'sales.deals.manage'))
 with check (private.has_permission(org_id,'sales.deals.manage'));
create policy sales_deals_delete_open_permission on public.sales_deals
 for delete to authenticated
 using (status<>'won' and private.has_permission(org_id,'sales.deals.manage'));

create policy finance_invoice_drafts_read_permission on public.finance_invoice_drafts
 for select to authenticated
 using (private.has_permission(org_id,'finance.invoice_drafts.read'));
create policy finance_invoice_drafts_review_permission on public.finance_invoice_drafts
 for update to authenticated
 using (status='pending_review' and private.has_permission(org_id,'finance.invoice_drafts.approve'))
 with check (status in ('approved','rejected')
   and reviewed_by=auth.uid() and reviewed_at is not null
   and private.has_permission(org_id,'finance.invoice_drafts.approve'));

grant select,insert,update,delete on public.sales_deals to authenticated;
grant select on public.finance_invoice_drafts to authenticated;
grant update(status,reviewed_by,reviewed_at,review_note)
 on public.finance_invoice_drafts to authenticated;
grant all on public.sales_deals,public.finance_invoice_drafts to service_role;

drop trigger if exists sales_deals_set_updated_at on public.sales_deals;
create trigger sales_deals_set_updated_at before update on public.sales_deals
 for each row execute function private.set_updated_at();

create or replace function private.guard_sales_deal_lifecycle()
returns trigger language plpgsql set search_path = ''
as $$
begin
 if tg_op='UPDATE' and old.status='won' and (
   new.id is distinct from old.id
   or new.org_id is distinct from old.org_id
   or new.source_lead_id is distinct from old.source_lead_id
   or new.customer_reference is distinct from old.customer_reference
   or new.title is distinct from old.title
   or new.amount is distinct from old.amount
   or new.currency is distinct from old.currency
   or new.status is distinct from old.status
   or new.won_at is distinct from old.won_at
   or new.created_by is distinct from old.created_by
   or new.created_at is distinct from old.created_at
 ) then
  raise exception 'A won deal is immutable' using errcode='23514';
 end if;
 if new.status='won' and new.won_at is null then
  new.won_at := clock_timestamp();
 elsif new.status<>'won' then
  new.won_at := null;
 end if;
 return new;
end;
$$;

drop trigger if exists sales_deals_guard_lifecycle on public.sales_deals;
create trigger sales_deals_guard_lifecycle before insert or update on public.sales_deals
 for each row execute function private.guard_sales_deal_lifecycle();

create or replace function private.emit_sales_deal_won()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
 if new.status='won' and coalesce((to_jsonb(old)->>'status') is distinct from 'won',true) then
  insert into public.integration_outbox(
   org_id,event_type,event_version,producer_module,aggregate_type,aggregate_id,
   payload,idempotency_key
  ) values (
   new.org_id,'sales.deal.won',1,'sales','sales_deal',new.id::text,
   jsonb_build_object(
    'deal_id',new.id,
    'lead_id',new.source_lead_id,
    'amount',new.amount,
    'currency',new.currency::text,
    'closed_at',new.won_at,
    'customer_reference',new.customer_reference
   ),
   'sales-deal-won:'||new.id::text
  ) on conflict(org_id,idempotency_key) do nothing;
 end if;
 return new;
end;
$$;

drop trigger if exists sales_deals_emit_won_event on public.sales_deals;
create trigger sales_deals_emit_won_event after insert or update of status on public.sales_deals
 for each row execute function private.emit_sales_deal_won();
revoke all on function private.guard_sales_deal_lifecycle() from public,anon,authenticated;
revoke all on function private.emit_sales_deal_won() from public,anon,authenticated;

-- Called by a trusted server worker for a currently leased Finance delivery.
-- Invoice requests are idempotent by (org_id, source_event_id).
create or replace function public.consume_sales_deal_won(
 p_delivery_id uuid,
 p_lock_token uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
 v_org_id uuid;
 v_event_id uuid;
 v_payload jsonb;
begin
 select d.org_id,d.event_id,o.payload
 into v_org_id,v_event_id,v_payload
 from public.module_event_deliveries d
 join public.integration_outbox o
   on o.org_id=d.org_id and o.id=d.event_id
 where d.id=p_delivery_id
   and d.subscriber_module='finance'
   and d.status='processing'
   and d.lock_token=p_lock_token
   and o.event_type='sales.deal.won'
   and o.event_version=1
 for update of d;

 if not found then
  return false;
 end if;

 if not exists (
  select 1 from public.organization_modules om
  where om.org_id=v_org_id and om.module_code='finance' and om.is_enabled
 ) then
  raise exception 'Finance module is not enabled for this organization' using errcode='23514';
 end if;

 if nullif(trim(v_payload->>'customer_reference'),'') is null then
  raise exception 'Event is missing customer_reference' using errcode='23514';
 end if;

 insert into public.finance_invoice_drafts(
  org_id,source_event_id,deal_id,customer_reference,amount,currency
 ) values (
  v_org_id,v_event_id,(v_payload->>'deal_id')::uuid,
  v_payload->>'customer_reference',(v_payload->>'amount')::numeric,
  (v_payload->>'currency')::public.currency_code
 ) on conflict(org_id,source_event_id) do nothing;

 update public.module_event_deliveries
 set status='processed',processed_at=clock_timestamp(),
     locked_at=null,lock_token=null,last_error_code=null
 where id=p_delivery_id and status='processing' and lock_token=p_lock_token;

 return found;
end;
$$;

revoke all on function public.consume_sales_deal_won(uuid,uuid) from public,anon,authenticated;
grant execute on function public.consume_sales_deal_won(uuid,uuid) to service_role;

commit;
