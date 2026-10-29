alter table public.order_item_fulfillments
add column component_menu_item_id uuid references public.menu_items(id) on delete restrict,
add column idempotency_key text check (
  idempotency_key is null or length(idempotency_key) between 8 and 200
);

create unique index order_item_fulfillments_idempotency_idx
on public.order_item_fulfillments(idempotency_key)
where idempotency_key is not null;

create index order_item_fulfillments_component_idx
on public.order_item_fulfillments(order_item_id, component_menu_item_id);

create or replace function public.place_order(
  p_table_session_id uuid,
  p_staff_id uuid,
  p_items jsonb,
  p_notes text,
  p_idempotency_key text
)
returns table(order_id uuid, was_created boolean)
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_session_status public.table_session_status;
  v_order_id uuid;
  v_existing_session_id uuid;
  v_existing_staff_id uuid;
  v_item_count integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;

  if p_notes is not null and length(p_notes) > 500 then
    raise exception using errcode = '22023', message = 'order notes are too long';
  end if;

  if jsonb_typeof(p_items) <> 'array'
    or jsonb_array_length(p_items) < 1
    or jsonb_array_length(p_items) > 50 then
    raise exception using errcode = '22023', message = 'order items must contain between 1 and 50 entries';
  end if;

  select o.id, o.table_session_id, o.created_by_staff_id
  into v_order_id, v_existing_session_id, v_existing_staff_id
  from public.orders o
  where o.idempotency_key = p_idempotency_key;

  if v_order_id is not null then
    if v_existing_session_id <> p_table_session_id or v_existing_staff_id <> p_staff_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another request';
    end if;
    return query select v_order_id, false;
    return;
  end if;

  select ts.status
  into v_session_status
  from public.table_sessions ts
  where ts.id = p_table_session_id
  for update;

  if not found then
    raise exception using errcode = 'P0002', message = 'table session not found';
  end if;
  if v_session_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'table session is not open for orders';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_items) item
    where jsonb_typeof(item) <> 'object'
      or coalesce(item ->> 'menu_item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
      or coalesce(item ->> 'quantity', '') !~ '^[1-9][0-9]?$'
  ) then
    raise exception using errcode = '22023', message = 'invalid order item';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_items) item
    group by item ->> 'menu_item_id'
    having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'duplicate menu item';
  end if;

  select count(*)::integer
  into v_item_count
  from jsonb_array_elements(p_items) item
  join public.menu_items mi on mi.id = (item ->> 'menu_item_id')::uuid
  where mi.is_active;

  if v_item_count <> jsonb_array_length(p_items) then
    raise exception using errcode = '22023', message = 'inactive or unknown menu item';
  end if;

  begin
    insert into public.orders(
      table_session_id,
      notes,
      idempotency_key,
      created_by_staff_id
    )
    values (
      p_table_session_id,
      nullif(btrim(p_notes), ''),
      p_idempotency_key,
      p_staff_id
    )
    returning id into v_order_id;
  exception when unique_violation then
    select o.id, o.table_session_id, o.created_by_staff_id
    into v_order_id, v_existing_session_id, v_existing_staff_id
    from public.orders o
    where o.idempotency_key = p_idempotency_key;

    if v_order_id is null
      or v_existing_session_id <> p_table_session_id
      or v_existing_staff_id <> p_staff_id then
      raise exception using errcode = '23505', message = 'idempotency key conflict';
    end if;
    return query select v_order_id, false;
    return;
  end;

  insert into public.order_items(
    order_id,
    menu_item_id,
    menu_name_snapshot,
    unit_price_snapshot,
    quantity,
    item_type
  )
  select
    v_order_id,
    mi.id,
    mi.name,
    mi.price,
    (item ->> 'quantity')::smallint,
    'PAID'::public.order_item_type
  from jsonb_array_elements(p_items) item
  join public.menu_items mi on mi.id = (item ->> 'menu_item_id')::uuid
  where mi.is_active;

  update public.table_sessions
  set version = version + 1
  where id = p_table_session_id;

  return query select v_order_id, true;
end;
$$;

create or replace function public.cancel_order(
  p_order_id uuid,
  p_staff_id uuid,
  p_reason text
)
returns table(order_id uuid, was_cancelled boolean)
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_order_status public.order_status;
  v_table_session_id uuid;
  v_session_status public.table_session_status;
begin
  if p_reason is null or length(btrim(p_reason)) not between 2 and 200 then
    raise exception using errcode = '22023', message = 'cancellation reason must be between 2 and 200 characters';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  select o.status, o.table_session_id, ts.status
  into v_order_status, v_table_session_id, v_session_status
  from public.orders o
  join public.table_sessions ts on ts.id = o.table_session_id
  where o.id = p_order_id
  for update of o, ts;

  if not found then
    raise exception using errcode = 'P0002', message = 'order not found';
  end if;
  if v_order_status = 'CANCELLED' then
    return query select p_order_id, false;
    return;
  end if;
  if v_session_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'table session is not open for cancellation';
  end if;
  if exists (
    select 1
    from public.order_items oi
    join public.order_item_fulfillments f on f.order_item_id = oi.id
    where oi.order_id = p_order_id
  ) then
    raise exception using errcode = '55000', message = 'fulfilled order cancellation policy is unconfirmed';
  end if;

  update public.orders
  set
    status = 'CANCELLED',
    cancelled_by_staff_id = p_staff_id,
    cancellation_reason = btrim(p_reason),
    cancelled_at = now()
  where id = p_order_id;

  update public.table_sessions
  set version = version + 1
  where id = v_table_session_id;

  return query select p_order_id, true;
end;
$$;

create or replace function public.record_order_item_fulfillment(
  p_order_item_id uuid,
  p_component_menu_item_id uuid,
  p_quantity smallint,
  p_staff_id uuid,
  p_idempotency_key text
)
returns table(
  fulfillment_id uuid,
  fulfilled_quantity integer,
  required_quantity integer,
  was_recorded boolean
)
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_order_status public.order_status;
  v_session_status public.table_session_status;
  v_menu_category public.menu_category;
  v_item_quantity integer;
  v_cancelled_quantity integer;
  v_component_quantity integer;
  v_fulfilled integer;
  v_required integer;
  v_fulfillment_id uuid;
  v_existing_item_id uuid;
  v_existing_component_id uuid;
  v_existing_quantity integer;
begin
  if p_quantity is null or p_quantity < 1 or p_quantity > 99 then
    raise exception using errcode = '22023', message = 'invalid fulfillment quantity';
  end if;
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  select
    o.status,
    ts.status,
    mi.category,
    oi.quantity,
    oi.cancelled_quantity
  into
    v_order_status,
    v_session_status,
    v_menu_category,
    v_item_quantity,
    v_cancelled_quantity
  from public.order_items oi
  join public.orders o on o.id = oi.order_id
  join public.table_sessions ts on ts.id = o.table_session_id
  join public.menu_items mi on mi.id = oi.menu_item_id
  where oi.id = p_order_item_id
  for update of oi;

  if not found then
    raise exception using errcode = 'P0002', message = 'order item not found';
  end if;
  if v_order_status <> 'CONFIRMED' then
    raise exception using errcode = '55000', message = 'cancelled order cannot be fulfilled';
  end if;
  if v_session_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'table session is not open for fulfillment';
  end if;

  select f.id, f.order_item_id, f.component_menu_item_id, f.quantity
  into v_fulfillment_id, v_existing_item_id, v_existing_component_id, v_existing_quantity
  from public.order_item_fulfillments f
  where f.idempotency_key = p_idempotency_key;

  if v_fulfillment_id is not null then
    if v_existing_item_id <> p_order_item_id
      or v_existing_component_id is distinct from p_component_menu_item_id
      or v_existing_quantity <> p_quantity then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another fulfillment';
    end if;
  end if;

  if v_menu_category = 'SET' then
    if p_component_menu_item_id is null then
      raise exception using errcode = '22023', message = 'set fulfillment requires a component';
    end if;

    select msc.quantity
    into v_component_quantity
    from public.order_items oi
    join public.menu_set_components msc on msc.set_menu_item_id = oi.menu_item_id
    where oi.id = p_order_item_id
      and msc.component_menu_item_id = p_component_menu_item_id;

    if not found then
      raise exception using errcode = '22023', message = 'menu item is not a component of this set';
    end if;
    v_required := (v_item_quantity - v_cancelled_quantity) * v_component_quantity;
  else
    if p_component_menu_item_id is not null then
      raise exception using errcode = '22023', message = 'non-set fulfillment cannot use a component';
    end if;
    v_required := v_item_quantity - v_cancelled_quantity;
  end if;

  select coalesce(sum(f.quantity), 0)::integer
  into v_fulfilled
  from public.order_item_fulfillments f
  where f.order_item_id = p_order_item_id
    and f.component_menu_item_id is not distinct from p_component_menu_item_id;

  if v_fulfillment_id is not null then
    return query select v_fulfillment_id, v_fulfilled, v_required, false;
    return;
  end if;

  if v_fulfilled + p_quantity > v_required then
    raise exception using errcode = '22023', message = 'fulfillment quantity exceeds remaining quantity';
  end if;

  insert into public.order_item_fulfillments(
    order_item_id,
    component_menu_item_id,
    quantity,
    fulfilled_by_staff_id,
    idempotency_key
  )
  values (
    p_order_item_id,
    p_component_menu_item_id,
    p_quantity,
    p_staff_id,
    p_idempotency_key
  )
  returning id into v_fulfillment_id;

  return query select v_fulfillment_id, v_fulfilled + p_quantity, v_required, true;
end;
$$;

revoke all on function public.place_order(uuid, uuid, jsonb, text, text) from public, anon, authenticated;
revoke all on function public.cancel_order(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.record_order_item_fulfillment(uuid, uuid, smallint, uuid, text) from public, anon, authenticated;

grant execute on function public.place_order(uuid, uuid, jsonb, text, text) to service_role;
grant execute on function public.cancel_order(uuid, uuid, text) to service_role;
grant execute on function public.record_order_item_fulfillment(uuid, uuid, smallint, uuid, text) to service_role;

comment on function public.place_order(uuid, uuid, jsonb, text, text) is
  'Atomic server-only phase 4 order placement with database-owned price snapshots.';
comment on function public.cancel_order(uuid, uuid, text) is
  'Atomic server-only cancellation. Fulfilled orders remain unchanged until policy is confirmed.';
comment on function public.record_order_item_fulfillment(uuid, uuid, smallint, uuid, text) is
  'Atomic server-only partial fulfillment, including independent set-component tracking.';
