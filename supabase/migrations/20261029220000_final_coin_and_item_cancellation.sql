-- Final event policy: sets earn three coins after full fulfillment. Sets are
-- not coin-redemption rewards. Existing order snapshots and ledger rows remain
-- unchanged.
update public.menu_items
set coin_earn_per_unit = 3,
    coin_redeem_cost = null,
    updated_at = now()
where category = 'SET';

create table public.order_item_cancellation_batches (
  id uuid primary key default gen_random_uuid(),
  table_session_id uuid not null references public.table_sessions(id) on delete restrict,
  cancelled_by_staff_id uuid not null references public.staff(id) on delete restrict,
  reason_code text not null check (reason_code in (
    'WRONG_MENU', 'ACCIDENTAL_ADD', 'DUPLICATE_ORDER',
    'CUSTOMER_REQUEST', 'SOLD_OUT', 'OTHER'
  )),
  reason_detail text check (reason_detail is null or length(reason_detail) between 2 and 200),
  requested_items jsonb not null check (
    jsonb_typeof(requested_items) = 'array'
    and jsonb_array_length(requested_items) between 1 and 50
  ),
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  created_at timestamptz not null default now(),
  check (reason_code <> 'OTHER' or reason_detail is not null)
);

create index order_item_cancellation_batches_session_created_idx
on public.order_item_cancellation_batches(table_session_id, created_at);

create table public.order_item_cancellations (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.order_item_cancellation_batches(id) on delete restrict,
  order_item_id uuid not null references public.order_items(id) on delete restrict,
  quantity smallint not null check (quantity > 0),
  active_quantity_before smallint not null check (active_quantity_before > 0),
  active_quantity_after smallint not null check (active_quantity_after >= 0),
  created_at timestamptz not null default now(),
  unique (batch_id, order_item_id),
  check (active_quantity_before - quantity = active_quantity_after)
);

create index order_item_cancellations_item_created_idx
on public.order_item_cancellations(order_item_id, created_at);

alter table public.order_item_cancellation_batches enable row level security;
alter table public.order_item_cancellations enable row level security;

revoke all on public.order_item_cancellation_batches from public, anon, authenticated;
revoke all on public.order_item_cancellations from public, anon, authenticated;
grant select on public.order_item_cancellation_batches to authenticated;
grant select on public.order_item_cancellations to authenticated;
grant all on public.order_item_cancellation_batches to service_role;
grant all on public.order_item_cancellations to service_role;

create policy "verified operators can read"
on public.order_item_cancellation_batches
for select to authenticated
using ((select private.is_active_staff()) or (select private.is_admin()));

create policy "verified operators can read"
on public.order_item_cancellations
for select to authenticated
using ((select private.is_active_staff()) or (select private.is_admin()));

create or replace function public.cancel_order_items(
  p_table_session_id uuid,
  p_staff_id uuid,
  p_items jsonb,
  p_reason_code text,
  p_reason_detail text,
  p_idempotency_key text
)
returns table(
  cancellation_batch_id uuid,
  cancelled_line_count integer,
  cancelled_total_quantity integer,
  was_created boolean
)
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_session_status public.table_session_status;
  v_normalized_items jsonb;
  v_reason_detail text := nullif(btrim(p_reason_detail), '');
  v_batch_id uuid;
  v_existing_session_id uuid;
  v_existing_staff_id uuid;
  v_existing_reason_code text;
  v_existing_reason_detail text;
  v_existing_items jsonb;
  v_line_count integer;
  v_total_quantity integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if p_reason_code is null or p_reason_code not in (
    'WRONG_MENU', 'ACCIDENTAL_ADD', 'DUPLICATE_ORDER',
    'CUSTOMER_REQUEST', 'SOLD_OUT', 'OTHER'
  ) then
    raise exception using errcode = '22023', message = 'invalid cancellation reason code';
  end if;
  if p_reason_detail is not null and v_reason_detail is null then
    raise exception using errcode = '22023', message = 'invalid cancellation reason detail';
  end if;
  if v_reason_detail is not null and length(v_reason_detail) not between 2 and 200 then
    raise exception using errcode = '22023', message = 'invalid cancellation reason detail';
  end if;
  if p_reason_code = 'OTHER' and v_reason_detail is null then
    raise exception using errcode = '22023', message = 'other cancellation reason detail is required';
  end if;
  if jsonb_typeof(p_items) <> 'array'
    or jsonb_array_length(p_items) not between 1 and 50 then
    raise exception using errcode = '22023', message = 'cancellation items must contain between 1 and 50 entries';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_items) item
    where jsonb_typeof(item) <> 'object'
      or coalesce(item ->> 'orderItemId', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
      or coalesce(item ->> 'quantity', '') !~ '^[1-9][0-9]?$'
  ) then
    raise exception using errcode = '22023', message = 'invalid cancellation item';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_items) item
    group by item ->> 'orderItemId'
    having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'duplicate cancellation item';
  end if;

  select jsonb_agg(
    jsonb_build_object(
      'orderItemId', (item ->> 'orderItemId')::uuid,
      'quantity', (item ->> 'quantity')::smallint
    ) order by item ->> 'orderItemId'
  )
  into v_normalized_items
  from jsonb_array_elements(p_items) item;

  select ts.status
  into v_session_status
  from public.table_sessions ts
  where ts.id = p_table_session_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'table session not found';
  end if;
  if v_session_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'table session is not open for cancellation';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('order-item-cancel:' || p_idempotency_key, 0)
  );

  select b.id, b.table_session_id, b.cancelled_by_staff_id, b.reason_code,
    b.reason_detail, b.requested_items
  into v_batch_id, v_existing_session_id, v_existing_staff_id,
    v_existing_reason_code, v_existing_reason_detail, v_existing_items
  from public.order_item_cancellation_batches b
  where b.idempotency_key = p_idempotency_key;

  if v_batch_id is not null then
    if v_existing_session_id <> p_table_session_id
      or v_existing_staff_id <> p_staff_id
      or v_existing_reason_code <> p_reason_code
      or v_existing_reason_detail is distinct from v_reason_detail
      or v_existing_items <> v_normalized_items then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another cancellation request';
    end if;
    select count(*)::integer, coalesce(sum(c.quantity), 0)::integer
    into v_line_count, v_total_quantity
    from public.order_item_cancellations c
    where c.batch_id = v_batch_id;
    return query select v_batch_id, v_line_count, v_total_quantity, false;
    return;
  end if;

  perform 1
  from public.order_items oi
  where oi.id in (
    select (item ->> 'orderItemId')::uuid
    from jsonb_array_elements(v_normalized_items) item
  )
  order by oi.id
  for update;

  if (
    select count(*)
    from public.order_items oi
    join public.orders o on o.id = oi.order_id
    where o.table_session_id = p_table_session_id
      and o.status = 'CONFIRMED'
      and oi.item_type = 'PAID'
      and oi.id in (
        select (item ->> 'orderItemId')::uuid
        from jsonb_array_elements(v_normalized_items) item
      )
  ) <> jsonb_array_length(v_normalized_items) then
    raise exception using errcode = '22023', message = 'cancellation item is not an unpaid paid-menu item in this session';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(v_normalized_items) item
    join public.order_items oi on oi.id = (item ->> 'orderItemId')::uuid
    where (item ->> 'quantity')::integer > oi.quantity - oi.cancelled_quantity
  ) then
    raise exception using errcode = '22023', message = 'cancellation quantity exceeds active quantity';
  end if;

  if exists (
    select 1
    from public.order_item_fulfillments f
    where f.order_item_id in (
      select (item ->> 'orderItemId')::uuid
      from jsonb_array_elements(v_normalized_items) item
    )
  ) then
    raise exception using errcode = '55000', message = 'fulfilled item cancellation requires administrator correction';
  end if;

  if exists (
    select 1
    from public.coin_transactions ct
    where ct.order_item_id in (
      select (item ->> 'orderItemId')::uuid
      from jsonb_array_elements(v_normalized_items) item
    )
  ) then
    raise exception using errcode = '55000', message = 'item with coin ledger history requires administrator correction';
  end if;

  if exists (
    select 1
    from public.benefit_allocations allocation
    join public.benefit_applications benefit
      on benefit.id = allocation.benefit_application_id
    where benefit.revoked_at is null
      and allocation.order_item_id in (
        select (item ->> 'orderItemId')::uuid
        from jsonb_array_elements(v_normalized_items) item
      )
  ) then
    raise exception using errcode = '55000', message = 'item with active benefit requires benefit revocation first';
  end if;

  insert into public.order_item_cancellation_batches(
    table_session_id, cancelled_by_staff_id, reason_code, reason_detail,
    requested_items, idempotency_key
  ) values (
    p_table_session_id, p_staff_id, p_reason_code, v_reason_detail,
    v_normalized_items, p_idempotency_key
  )
  returning id into v_batch_id;

  insert into public.order_item_cancellations(
    batch_id, order_item_id, quantity,
    active_quantity_before, active_quantity_after
  )
  select v_batch_id, oi.id, (item ->> 'quantity')::smallint,
    (oi.quantity - oi.cancelled_quantity)::smallint,
    (oi.quantity - oi.cancelled_quantity - (item ->> 'quantity')::smallint)::smallint
  from jsonb_array_elements(v_normalized_items) item
  join public.order_items oi on oi.id = (item ->> 'orderItemId')::uuid;

  update public.order_items oi
  set cancelled_quantity = oi.cancelled_quantity + (item ->> 'quantity')::smallint
  from jsonb_array_elements(v_normalized_items) item
  where oi.id = (item ->> 'orderItemId')::uuid;

  update public.table_sessions
  set version = version + 1
  where id = p_table_session_id;

  select count(*)::integer, coalesce(sum(c.quantity), 0)::integer
  into v_line_count, v_total_quantity
  from public.order_item_cancellations c
  where c.batch_id = v_batch_id;

  return query select v_batch_id, v_line_count, v_total_quantity, true;
end;
$$;

revoke all on function public.cancel_order_items(uuid, uuid, jsonb, text, text, text)
from public, anon, authenticated;
grant execute on function public.cancel_order_items(uuid, uuid, jsonb, text, text, text)
to service_role;

comment on function public.cancel_order_items(uuid, uuid, jsonb, text, text, text) is
  'Atomically cancels selected unfulfilled paid-menu quantities with an append-only reason and staff audit record.';
