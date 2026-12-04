-- CRM -> Sales vertical slice: qualifying a lead creates one Sales opportunity.
-- Additive and transactionally emitted; no direct CRM-to-Sales table writes.
begin;

-- The existing CRM event contract was introduced in migration 0004.
do $$
begin
  if not exists (
    select 1 from public.domain_event_catalog
    where event_type='crm.lead.qualified'
      and producer_module='crm'
      and is_active
      and payload_schema->'required' @> '["lead_id","qualified_at"]'::jsonb
  ) then
    raise exception 'Expected active crm.lead.qualified v1 event contract from migration 0004';
  end if;
end;
$$;

-- An opportunity may be qualified before its value is estimated.
-- A won deal must still have a positive amount before Finance can consume it.
alter table public.sales_deals
  drop constraint if exists sales_deals_amount_check;
alter table public.sales_deals
  add constraint sales_deals_amount_nonnegative check (amount >= 0);
alter table public.sales_deals
  add constraint sales_deals_won_amount_positive
  check (status <> 'won' or amount > 0);

-- Keep CRM source references tenant-safe and make conversion idempotent.
alter table public.sales_deals
  add constraint sales_deals_source_lead_fk
  foreign key (org_id,source_lead_id)
  references public.leads(org_id,id)
  on delete set null (source_lead_id)
  not valid;
alter table public.sales_deals
  validate constraint sales_deals_source_lead_fk;

create unique index sales_deals_org_source_lead_uidx
  on public.sales_deals(org_id,source_lead_id)
  where source_lead_id is not null;

-- CRM owns leads and emits only a minimal event envelope. PII stays in CRM.
create or replace function private.emit_crm_lead_qualified()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status='qualified'
     and (tg_op='INSERT' or old.status is distinct from 'qualified') then
    insert into public.integration_outbox(
      org_id,event_type,event_version,producer_module,aggregate_type,aggregate_id,
      payload,idempotency_key
    ) values (
      new.org_id,'crm.lead.qualified',1,'crm','lead',new.id::text,
      jsonb_build_object(
        'lead_id',new.id,
        'qualified_at',clock_timestamp(),
        'estimated_value',new.estimated_value,
        'currency',new.currency::text
      ),
      'crm-lead-qualified:'||new.id::text
    )
    on conflict(org_id,idempotency_key) do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists leads_emit_qualified_event on public.leads;
create trigger leads_emit_qualified_event
after insert or update of status on public.leads
for each row execute function private.emit_crm_lead_qualified();

revoke all on function private.emit_crm_lead_qualified() from public,anon,authenticated;

-- Trusted consumer: read the CRM-owned lead, create at most one Sales opportunity,
-- and acknowledge the delivery in the same database transaction.
create or replace function public.consume_crm_lead_qualified(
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
  v_lead_id uuid;
  v_lead_status public.lead_status;
  v_full_name text;
  v_company_name text;
  v_estimated_value numeric(14,2);
  v_currency public.currency_code;
  v_created_by uuid;
begin
  select d.org_id,d.event_id,o.payload
    into v_org_id,v_event_id,v_payload
  from public.module_event_deliveries d
  join public.integration_outbox o
    on o.org_id=d.org_id and o.id=d.event_id
  where d.id=p_delivery_id
    and d.subscriber_module='sales'
    and d.status='processing'
    and d.lock_token=p_lock_token
    and o.event_type='crm.lead.qualified'
    and o.event_version=1
  for update of d;

  if not found then
    return false;
  end if;

  if not exists (
    select 1 from public.organization_modules om
    where om.org_id=v_org_id and om.module_code='sales' and om.is_enabled
  ) then
    raise exception 'Sales module is not enabled for this organization'
      using errcode='23514';
  end if;

  v_lead_id := (v_payload->>'lead_id')::uuid;

  select l.status,l.full_name,l.company_name,l.estimated_value,l.currency,l.created_by
    into v_lead_status,v_full_name,v_company_name,v_estimated_value,v_currency,v_created_by
  from public.leads l
  where l.org_id=v_org_id and l.id=v_lead_id
  for share;

  -- A deleted or no-longer-qualified lead is a stale business event, not a retryable outage.
  if not found or v_lead_status not in ('qualified','proposal') then
    update public.module_event_deliveries
    set status='processed',processed_at=clock_timestamp(),
        locked_at=null,lock_token=null,last_error_code=null
    where id=p_delivery_id and status='processing' and lock_token=p_lock_token;
    return found;
  end if;

  insert into public.sales_deals(
    org_id,source_lead_id,customer_reference,title,amount,currency,status,created_by
  ) values (
    v_org_id,
    v_lead_id,
    'CRM-'||v_lead_id::text,
    left('Opportunity - '||coalesce(nullif(trim(v_company_name),''),v_full_name),180),
    v_estimated_value,
    v_currency,
    'open',
    v_created_by
  )
  on conflict (org_id,source_lead_id) where source_lead_id is not null
  do nothing;

  update public.module_event_deliveries
  set status='processed',processed_at=clock_timestamp(),
      locked_at=null,lock_token=null,last_error_code=null
  where id=p_delivery_id and status='processing' and lock_token=p_lock_token;

  return found;
end;
$$;

revoke all on function public.consume_crm_lead_qualified(uuid,uuid)
  from public,anon,authenticated;
grant execute on function public.consume_crm_lead_qualified(uuid,uuid)
  to service_role;

commit;
