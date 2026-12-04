-- Transactional event fan-out, worker leases, acknowledgements and retry behavior.
-- Run only against the disposable PostgreSQL database created by database.yml.
begin;

insert into auth.users(id,instance_id,aud,role,email,encrypted_password,email_confirmed_at,created_at,updated_at,raw_app_meta_data,raw_user_meta_data) values
 ('61000000-0000-4000-8000-000000000001','00000000-0000-0000-0000-000000000000','authenticated','authenticated','dispatcher-owner-a@test.invalid','',now(),now(),now(),'{ "provider":"email","providers":["email"] }','{"full_name":"Dispatcher Owner A"}');

insert into public.organizations(id,name,slug,created_by) values
 ('aaaaaaaa-6100-6100-8100-000000000001','Dispatcher Tenant A','dispatcher-tenant-a','61000000-0000-4000-8000-000000000001');

insert into public.organization_modules(org_id,module_code,is_enabled,enabled_by,enabled_at) values
 ('aaaaaaaa-6100-6100-8100-000000000001','crm',true,'61000000-0000-4000-8000-000000000001',now()),
 ('aaaaaaaa-6100-6100-8100-000000000001','finance',true,'61000000-0000-4000-8000-000000000001',now());

insert into public.organization_memberships(org_id,user_id,role) values
 ('aaaaaaaa-6100-6100-8100-000000000001','61000000-0000-4000-8000-000000000001','owner');

insert into public.module_event_subscriptions(org_id,subscriber_module,event_type,created_by)
values ('aaaaaaaa-6100-6100-8100-000000000001','finance','crm.lead.created',
 '61000000-0000-4000-8000-000000000001');

set local role authenticated;
select set_config('request.jwt.claim.sub','61000000-0000-4000-8000-000000000001',true);
do $$
begin
  if has_table_privilege(current_user,'public.module_event_deliveries','SELECT') then
    raise exception 'Authenticated role must not read module event deliveries';
  end if;
  if has_function_privilege(current_user,'public.claim_module_event_deliveries(integer,integer)','EXECUTE') then
    raise exception 'Authenticated role must not claim module event deliveries';
  end if;
end $$;

reset role;
set local role service_role;
do $$
declare
  v_event_id uuid;
  v_delivery_id uuid;
  v_lock_token uuid;
  v_count integer;
  v_ack boolean;
  v_retry_status text;
  v_payload jsonb;
begin
  insert into public.integration_outbox(
    org_id,event_type,event_version,producer_module,aggregate_type,aggregate_id,
    payload,idempotency_key
  ) values (
    'aaaaaaaa-6100-6100-8100-000000000001','crm.lead.created',1,'crm','lead','lead-001',
    '{"lead_id":"lead-001","created_at":"2026-12-04T12:00:00Z"}','dispatcher-test-event-0001'
  ) returning id into v_event_id;

  select count(*) into v_count
  from public.module_event_deliveries
  where org_id='aaaaaaaa-6100-6100-8100-000000000001'
    and event_id=v_event_id and subscriber_module='finance';
  if v_count <> 1 then
    raise exception 'One subscribed module must receive exactly one delivery record';
  end if;

  select count(*) into v_count
  from public.claim_module_event_deliveries(10,300);
  if v_count <> 1 then
    raise exception 'Worker should atomically claim exactly one delivery';
  end if;

  select d.delivery_id,d.lock_token,d.payload
  into v_delivery_id,v_lock_token,v_payload
  from public.claim_module_event_deliveries(10,300) d;
  if v_delivery_id is not null then
    raise exception 'A currently leased delivery must not be claimed twice';
  end if;

  -- Recover the lease metadata from the delivery row for acknowledgement.
  select id,lock_token into v_delivery_id,v_lock_token
  from public.module_event_deliveries where event_id=v_event_id;
  if v_lock_token is null then
    raise exception 'Claim must create a worker lease token';
  end if;

  v_ack := public.ack_module_event_delivery(v_delivery_id,v_lock_token);
  if not v_ack then
    raise exception 'Current lease must be acknowledged';
  end if;
  if public.ack_module_event_delivery(v_delivery_id,v_lock_token) then
    raise exception 'A stale lease must not acknowledge an already processed delivery';
  end if;

  insert into public.integration_outbox(
    org_id,event_type,event_version,producer_module,aggregate_type,aggregate_id,
    payload,idempotency_key
  ) values (
    'aaaaaaaa-6100-6100-8100-000000000001','crm.lead.created',1,'crm','lead','lead-002',
    '{"lead_id":"lead-002","created_at":"2026-12-04T12:01:00Z"}','dispatcher-test-event-0002'
  ) returning id into v_event_id;

  select delivery_id,lock_token into v_delivery_id,v_lock_token
  from public.claim_module_event_deliveries(10,300);
  if v_delivery_id is null then
    raise exception 'Second delivery should be claimable';
  end if;
  v_retry_status := public.retry_module_event_delivery(v_delivery_id,v_lock_token,'TEMPORARY_FAILURE',1);
  if v_retry_status <> 'dead_letter' then
    raise exception 'Delivery should move to dead letter at its configured attempt limit';
  end if;
end $$;
reset role;
rollback;
