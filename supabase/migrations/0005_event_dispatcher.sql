begin;

-- One durable delivery record per organization, event and consuming module.
alter table public.integration_outbox
  add constraint integration_outbox_org_id_id_key unique(org_id,id);

create table public.module_event_deliveries (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null,
  event_id uuid not null,
  subscriber_module text not null references public.business_modules(code) on delete restrict,
  status text not null default 'pending'
    check (status in ('pending','processing','processed','failed','dead_letter')),
  attempts integer not null default 0 check (attempts >= 0),
  available_at timestamptz not null default now(),
  locked_at timestamptz,
  lock_token uuid,
  last_error_code text check (last_error_code is null or last_error_code ~ '^[A-Z0-9_]{1,64}$'),
  created_at timestamptz not null default now(),
  processed_at timestamptz,
  unique(org_id,event_id,subscriber_module),
  foreign key(org_id,event_id)
    references public.integration_outbox(org_id,id) on delete restrict,
  check (
    (status='processing' and locked_at is not null and lock_token is not null)
    or (status<>'processing' and lock_token is null)
  )
);

create index module_event_deliveries_ready_idx
  on public.module_event_deliveries(available_at,created_at)
  where status in ('pending','failed');
create index module_event_deliveries_expired_lease_idx
  on public.module_event_deliveries(locked_at)
  where status='processing';
create index module_event_deliveries_org_status_idx
  on public.module_event_deliveries(org_id,subscriber_module,status,created_at desc);

alter table public.module_event_deliveries enable row level security;
revoke all on public.module_event_deliveries from public,anon,authenticated;
grant all on public.module_event_deliveries to service_role;

create or replace function private.enqueue_module_event_deliveries()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.module_event_deliveries(org_id,event_id,subscriber_module)
  select new.org_id,new.id,s.subscriber_module
  from public.module_event_subscriptions s
  join public.organization_modules om
    on om.org_id=s.org_id
   and om.module_code=s.subscriber_module
   and om.is_enabled
  where s.org_id=new.org_id
    and s.event_type=new.event_type
    and s.event_version=new.event_version
    and s.is_enabled
  on conflict(org_id,event_id,subscriber_module) do nothing;

  return new;
end;
$$;

drop trigger if exists integration_outbox_enqueue_consumers on public.integration_outbox;
create trigger integration_outbox_enqueue_consumers
after insert on public.integration_outbox
for each row execute function private.enqueue_module_event_deliveries();
revoke all on function private.enqueue_module_event_deliveries() from public,anon,authenticated;

-- Atomically lease a bounded batch. Expired leases are reclaimed after worker crashes.
create or replace function public.claim_module_event_deliveries(
  p_limit integer default 25,
  p_lease_seconds integer default 300
)
returns table (
  delivery_id uuid,
  event_id uuid,
  org_id uuid,
  subscriber_module text,
  event_type text,
  event_version integer,
  payload jsonb,
  attempt integer,
  lock_token uuid
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'p_limit must be between 1 and 100' using errcode='22023';
  end if;
  if p_lease_seconds is null or p_lease_seconds < 30 or p_lease_seconds > 3600 then
    raise exception 'p_lease_seconds must be between 30 and 3600' using errcode='22023';
  end if;

  return query
  with candidates as (
    select d.id
    from public.module_event_deliveries d
    where (
      (d.status in ('pending','failed') and d.available_at <= clock_timestamp())
      or (d.status='processing'
        and d.locked_at < clock_timestamp() - make_interval(secs => p_lease_seconds))
    )
    order by d.available_at,d.created_at
    for update skip locked
    limit p_limit
  ),
  claimed as (
    update public.module_event_deliveries d
    set status='processing',
        attempts=d.attempts+1,
        locked_at=clock_timestamp(),
        lock_token=gen_random_uuid(),
        last_error_code=null
    from candidates c
    where d.id=c.id
    returning d.id,d.event_id,d.org_id,d.subscriber_module,d.attempts,d.lock_token
  )
  select c.id,c.event_id,c.org_id,c.subscriber_module,
         o.event_type,o.event_version,o.payload,c.attempts,c.lock_token
  from claimed c
  join public.integration_outbox o
    on o.org_id=c.org_id and o.id=c.event_id;
end;
$$;

create or replace function public.ack_module_event_delivery(
  p_delivery_id uuid,
  p_lock_token uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.module_event_deliveries
  set status='processed',
      processed_at=clock_timestamp(),
      locked_at=null,
      lock_token=null,
      last_error_code=null
  where id=p_delivery_id
    and status='processing'
    and lock_token=p_lock_token;

  return found;
end;
$$;

create or replace function public.retry_module_event_delivery(
  p_delivery_id uuid,
  p_lock_token uuid,
  p_error_code text,
  p_max_attempts integer default 8
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempts integer;
  v_status text;
begin
  if p_error_code is null or p_error_code !~ '^[A-Z0-9_]{1,64}$' then
    raise exception 'p_error_code must be a safe uppercase code' using errcode='22023';
  end if;
  if p_max_attempts is null or p_max_attempts < 1 or p_max_attempts > 20 then
    raise exception 'p_max_attempts must be between 1 and 20' using errcode='22023';
  end if;

  update public.module_event_deliveries d
  set status=case when d.attempts >= p_max_attempts then 'dead_letter' else 'failed' end,
      available_at=case
        when d.attempts >= p_max_attempts then d.available_at
        else clock_timestamp() + make_interval(secs => least(3600,(5 * power(2,least(d.attempts,10)))::integer))
      end,
      locked_at=null,
      lock_token=null,
      last_error_code=p_error_code
  where d.id=p_delivery_id
    and d.status='processing'
    and d.lock_token=p_lock_token
  returning d.attempts,d.status into v_attempts,v_status;

  if not found then
    return 'stale_lease';
  end if;
  return v_status;
end;
$$;

revoke all on function public.claim_module_event_deliveries(integer,integer) from public,anon,authenticated;
revoke all on function public.ack_module_event_delivery(uuid,uuid) from public,anon,authenticated;
revoke all on function public.retry_module_event_delivery(uuid,uuid,text,integer) from public,anon,authenticated;
grant execute on function public.claim_module_event_deliveries(integer,integer) to service_role;
grant execute on function public.ack_module_event_delivery(uuid,uuid) to service_role;
grant execute on function public.retry_module_event_delivery(uuid,uuid,text,integer) to service_role;

commit;
