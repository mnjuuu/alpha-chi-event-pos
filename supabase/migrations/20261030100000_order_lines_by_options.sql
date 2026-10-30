-- Allow the same menu on several lines of one order when the options differ.
-- Each line keeps its own option snapshot, price snapshot and coin row.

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
  v_item jsonb;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if p_notes is not null and length(p_notes) > 500 then
    raise exception using errcode = '22023', message = 'order notes are too long';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 1 or jsonb_array_length(p_items) > 50 then
    raise exception using errcode = '22023', message = 'order items must contain between 1 and 50 entries';
  end if;

  select o.id, o.table_session_id, o.created_by_staff_id
  into v_order_id, v_existing_session_id, v_existing_staff_id
  from public.orders o where o.idempotency_key = p_idempotency_key;
  if v_order_id is not null then
    if v_existing_session_id <> p_table_session_id or v_existing_staff_id <> p_staff_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another request';
    end if;
    return query select v_order_id, false; return;
  end if;

  select ts.status into v_session_status
  from public.table_sessions ts where ts.id = p_table_session_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_session_status <> 'OPEN' then raise exception using errcode = '55000', message = 'table session is not open for orders'; end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  if exists (
    select 1 from jsonb_array_elements(p_items) item
    where jsonb_typeof(item) <> 'object'
      or coalesce(item ->> 'menu_item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
      or coalesce(item ->> 'quantity', '') !~ '^[1-9][0-9]?$'
  ) then raise exception using errcode = '22023', message = 'invalid order item'; end if;

  select count(*)::integer into v_item_count
  from jsonb_array_elements(p_items) item
  join public.menu_items mi on mi.id = (item ->> 'menu_item_id')::uuid where mi.is_active;
  if v_item_count <> jsonb_array_length(p_items) then
    raise exception using errcode = '22023', message = 'inactive or unknown menu item';
  end if;
  for v_item in select value from jsonb_array_elements(p_items) loop
    perform private.normalize_set_options((v_item ->> 'menu_item_id')::uuid, v_item -> 'options');
  end loop;
  -- The same menu may appear on several lines when its options differ
  -- (e.g. A set basic x2 + soy x1). Identical menu + options is a duplicate.
  if exists (
    select 1 from jsonb_array_elements(p_items) item
    group by item ->> 'menu_item_id', private.normalize_set_options((item ->> 'menu_item_id')::uuid, item -> 'options')
    having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'duplicate menu item';
  end if;

  begin
    insert into public.orders(table_session_id, notes, idempotency_key, created_by_staff_id)
    values (p_table_session_id, nullif(btrim(p_notes), ''), p_idempotency_key, p_staff_id)
    returning id into v_order_id;
  exception when unique_violation then
    select o.id, o.table_session_id, o.created_by_staff_id
    into v_order_id, v_existing_session_id, v_existing_staff_id
    from public.orders o where o.idempotency_key = p_idempotency_key;
    if v_order_id is null or v_existing_session_id <> p_table_session_id or v_existing_staff_id <> p_staff_id then
      raise exception using errcode = '23505', message = 'idempotency key conflict';
    end if;
    return query select v_order_id, false; return;
  end;

  insert into public.order_items(
    order_id, menu_item_id, menu_name_snapshot, unit_price_snapshot, quantity, item_type,
    coin_earn_per_unit_snapshot, option_snapshot
  )
  select v_order_id, mi.id, mi.name, mi.price, (item ->> 'quantity')::smallint,
    'PAID'::public.order_item_type, mi.coin_earn_per_unit,
    private.normalize_set_options(mi.id, item -> 'options')
  from jsonb_array_elements(p_items) item
  join public.menu_items mi on mi.id = (item ->> 'menu_item_id')::uuid where mi.is_active;

  -- Coins are earned the moment the order is confirmed (same transaction, so a
  -- failed order never earns). Replays return above before reaching this point.
  if exists (
    select 1 from public.table_sessions ts
    join public.physical_tables pt on pt.id = ts.physical_table_id
    where ts.id = p_table_session_id and pt.kind = 'GENERAL'
  ) then
    insert into public.coin_transactions(
      table_session_id, order_item_id, transaction_type, delta, item_quantity,
      reason, idempotency_key, created_by_staff_id
    )
    select p_table_session_id, oi.id, 'EARN', (oi.quantity * oi.coin_earn_per_unit_snapshot)::smallint,
      oi.quantity, '주문 확정 코인 지급', 'order-earn-' || oi.id::text, p_staff_id
    from public.order_items oi
    where oi.order_id = v_order_id and oi.item_type = 'PAID' and oi.coin_earn_per_unit_snapshot > 0
    on conflict (idempotency_key) do nothing;
  end if;

  update public.table_sessions set version = version + 1 where id = p_table_session_id;
  return query select v_order_id, true;
end;
$$;
