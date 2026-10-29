-- Set-menu coin redemption and immutable A/F selection snapshots.

alter table public.order_items
add column if not exists option_snapshot jsonb not null default '{}'::jsonb
check (jsonb_typeof(option_snapshot) = 'object');

update public.menu_items
set coin_redeem_cost = 3,
    updated_at = now()
where category = 'SET';

create or replace function private.normalize_set_options(
  p_menu_item_id uuid,
  p_options jsonb
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_sku text;
  v_flavor text;
  v_type text;
  v_detail_id uuid;
  v_detail_name text;
  v_detail_sku text;
begin
  select mi.sku into v_sku
  from public.menu_items mi
  where mi.id = p_menu_item_id and mi.is_active;

  if not found then
    raise exception using errcode = '22023', message = 'inactive or unknown menu item';
  end if;

  if v_sku = 'SET-A' then
    if p_options is null or jsonb_typeof(p_options) <> 'object' then
      raise exception using errcode = '22023', message = 'SET-A chicken flavor is required';
    end if;
    v_flavor := p_options ->> 'chickenFlavor';
    if v_flavor is null or v_flavor not in ('BASIC', 'SOY', 'SPICY') then
      raise exception using errcode = '22023', message = 'invalid SET-A chicken flavor';
    end if;
    return jsonb_build_object(
      'kind', 'A_CHICKEN',
      'chickenFlavor', v_flavor,
      'chickenFlavorLabel', case v_flavor when 'BASIC' then '기본' when 'SOY' then '간장' else '양념' end
    );
  end if;

  if v_sku = 'SET-F' then
    if p_options is null or jsonb_typeof(p_options) <> 'object'
      or coalesce(p_options ->> 'dessertMenuItemId', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$' then
      raise exception using errcode = '22023', message = 'SET-F dessert selection is required';
    end if;
    v_type := p_options ->> 'dessertType';
    v_detail_id := (p_options ->> 'dessertMenuItemId')::uuid;
    select mi.name, mi.sku into v_detail_name, v_detail_sku
    from public.menu_items mi
    where mi.id = v_detail_id and mi.is_active;

    if v_type = 'SORBET' and v_detail_sku not in ('FOOD-019', 'FOOD-020') then
      raise exception using errcode = '22023', message = 'invalid SET-F sorbet selection';
    elsif v_type = 'BINGSU' and v_detail_sku not in ('FOOD-021', 'FOOD-022') then
      raise exception using errcode = '22023', message = 'invalid SET-F bingsu selection';
    elsif v_type not in ('SORBET', 'BINGSU') then
      raise exception using errcode = '22023', message = 'invalid SET-F dessert type';
    end if;

    return jsonb_build_object(
      'kind', 'F_DESSERT',
      'dessertType', v_type,
      'dessertTypeLabel', case v_type when 'SORBET' then '샤베트류' else '빙수류' end,
      'dessertMenuItemId', v_detail_id,
      'dessertMenuName', v_detail_name,
      'dessertChoiceLabel', case v_detail_sku when 'FOOD-019' then 'A샤베트' when 'FOOD-020' then 'B샤베트' else v_detail_name end
    );
  end if;

  if p_options is not null and p_options <> '{}'::jsonb then
    raise exception using errcode = '22023', message = 'menu item does not accept set options';
  end if;
  return '{}'::jsonb;
end;
$$;

revoke all on function private.normalize_set_options(uuid, jsonb) from public, anon, authenticated;
grant execute on function private.normalize_set_options(uuid, jsonb) to service_role;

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
  if exists (select 1 from jsonb_array_elements(p_items) item group by item ->> 'menu_item_id' having count(*) > 1) then
    raise exception using errcode = '22023', message = 'duplicate menu item';
  end if;

  select count(*)::integer into v_item_count
  from jsonb_array_elements(p_items) item
  join public.menu_items mi on mi.id = (item ->> 'menu_item_id')::uuid where mi.is_active;
  if v_item_count <> jsonb_array_length(p_items) then
    raise exception using errcode = '22023', message = 'inactive or unknown menu item';
  end if;
  for v_item in select value from jsonb_array_elements(p_items) loop
    perform private.normalize_set_options((v_item ->> 'menu_item_id')::uuid, v_item -> 'options');
  end loop;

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

  update public.table_sessions set version = version + 1 where id = p_table_session_id;
  return query select v_order_id, true;
end;
$$;

create or replace function public.record_order_item_fulfillment(
  p_order_item_id uuid, p_component_menu_item_id uuid, p_quantity smallint,
  p_staff_id uuid, p_idempotency_key text
)
returns table(fulfillment_id uuid, fulfilled_quantity integer, required_quantity integer, was_recorded boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_order_id uuid; v_table_session_id uuid;
  v_order_status public.order_status; v_session_status public.table_session_status;
  v_menu_category public.menu_category; v_menu_sku text; v_options jsonb;
  v_item_quantity integer; v_cancelled_quantity integer; v_component_quantity integer;
  v_fulfilled integer; v_required integer; v_fulfillment_id uuid;
  v_existing_item_id uuid; v_existing_component_id uuid; v_existing_quantity integer;
  v_selected_dessert_id uuid;
begin
  if p_quantity is null or p_quantity < 1 or p_quantity > 99 then raise exception using errcode = '22023', message = 'invalid fulfillment quantity'; end if;
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then raise exception using errcode = '22023', message = 'invalid idempotency key'; end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then raise exception using errcode = '42501', message = 'active staff is required'; end if;

  select oi.order_id, o.table_session_id into v_order_id, v_table_session_id
  from public.order_items oi join public.orders o on o.id = oi.order_id where oi.id = p_order_item_id;
  if not found then raise exception using errcode = 'P0002', message = 'order item not found'; end if;
  select ts.status into v_session_status from public.table_sessions ts
  where ts.id = v_table_session_id for update;
  select o.status into v_order_status from public.orders o where o.id = v_order_id for update;
  select mi.category, mi.sku, oi.quantity, oi.cancelled_quantity, oi.option_snapshot
  into v_menu_category, v_menu_sku, v_item_quantity, v_cancelled_quantity, v_options
  from public.order_items oi join public.menu_items mi on mi.id = oi.menu_item_id
  where oi.id = p_order_item_id for update of oi;
  if v_order_status <> 'CONFIRMED' then raise exception using errcode = '55000', message = 'cancelled order cannot be fulfilled'; end if;
  if v_session_status <> 'OPEN' then raise exception using errcode = '55000', message = 'table session is not open for fulfillment'; end if;

  select f.id, f.order_item_id, f.component_menu_item_id, f.quantity
  into v_fulfillment_id, v_existing_item_id, v_existing_component_id, v_existing_quantity
  from public.order_item_fulfillments f where f.idempotency_key = p_idempotency_key;
  if v_fulfillment_id is not null and (v_existing_item_id <> p_order_item_id
    or v_existing_component_id is distinct from p_component_menu_item_id or v_existing_quantity <> p_quantity) then
    raise exception using errcode = '23505', message = 'idempotency key belongs to another fulfillment';
  end if;

  if v_menu_category = 'SET' then
    if p_component_menu_item_id is null then raise exception using errcode = '22023', message = 'set fulfillment requires a component'; end if;
    if v_menu_sku = 'SET-F' then
      v_selected_dessert_id := nullif(v_options ->> 'dessertMenuItemId', '')::uuid;
    end if;
    if v_menu_sku = 'SET-F' and p_component_menu_item_id = v_selected_dessert_id then
      select msc.quantity into v_component_quantity
      from public.menu_set_components msc
      join public.menu_items component on component.id = msc.component_menu_item_id
      join public.order_items oi on oi.menu_item_id = msc.set_menu_item_id
      where oi.id = p_order_item_id and component.sku = 'FOOD-019';
    else
      select msc.quantity into v_component_quantity
      from public.order_items oi
      join public.menu_set_components msc on msc.set_menu_item_id = oi.menu_item_id
      join public.menu_items component on component.id = msc.component_menu_item_id
      where oi.id = p_order_item_id and msc.component_menu_item_id = p_component_menu_item_id
        and not (v_menu_sku = 'SET-F' and component.sku = 'FOOD-019');
    end if;
    if not found then raise exception using errcode = '22023', message = 'menu item is not a component of this set'; end if;
    v_required := (v_item_quantity - v_cancelled_quantity) * v_component_quantity;
  else
    if p_component_menu_item_id is not null then raise exception using errcode = '22023', message = 'non-set fulfillment cannot use a component'; end if;
    v_required := v_item_quantity - v_cancelled_quantity;
  end if;

  select coalesce(sum(f.quantity), 0)::integer into v_fulfilled
  from public.order_item_fulfillments f where f.order_item_id = p_order_item_id
    and f.component_menu_item_id is not distinct from p_component_menu_item_id;
  if v_fulfillment_id is not null then return query select v_fulfillment_id, v_fulfilled, v_required, false; return; end if;
  if v_fulfilled + p_quantity > v_required then raise exception using errcode = '22023', message = 'fulfillment quantity exceeds remaining quantity'; end if;

  insert into public.order_item_fulfillments(order_item_id, component_menu_item_id, quantity, fulfilled_by_staff_id, idempotency_key)
  values (p_order_item_id, p_component_menu_item_id, p_quantity, p_staff_id, p_idempotency_key)
  returning id into v_fulfillment_id;
  update public.table_sessions set version = version + 1 where id = v_table_session_id;
  return query select v_fulfillment_id, v_fulfilled + p_quantity, v_required, true;
end;
$$;

create or replace function public.redeem_coins_with_options(
  p_table_session_id uuid, p_menu_item_id uuid, p_quantity smallint, p_options jsonb,
  p_staff_id uuid, p_idempotency_key text
)
returns table(order_id uuid, order_item_id uuid, coin_transaction_id uuid, coin_delta integer, was_recorded boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status; v_kind public.table_kind; v_cost integer; v_name text; v_options jsonb;
  v_order_id uuid; v_item_id uuid; v_tx_id uuid; v_existing_session_id uuid;
  v_existing_quantity integer; v_existing_delta integer;
begin
  if p_quantity is null or p_quantity < 1 or p_quantity > 99 then raise exception using errcode = '22023', message = 'invalid redemption quantity'; end if;
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then raise exception using errcode = '22023', message = 'invalid idempotency key'; end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then raise exception using errcode = '42501', message = 'active staff is required'; end if;
  select ct.id, ct.table_session_id, ct.order_item_id, ct.item_quantity, ct.delta, oi.order_id
  into v_tx_id, v_existing_session_id, v_item_id, v_existing_quantity, v_existing_delta, v_order_id
  from public.coin_transactions ct join public.order_items oi on oi.id = ct.order_item_id
  where ct.idempotency_key = p_idempotency_key;
  if v_tx_id is not null then
    if v_existing_session_id <> p_table_session_id or v_existing_quantity <> p_quantity then raise exception using errcode = '23505', message = 'idempotency key belongs to another coin transaction'; end if;
    return query select v_order_id, v_item_id, v_tx_id, v_existing_delta, false; return;
  end if;
  select ts.status, pt.kind into v_status, v_kind
  from public.table_sessions ts join public.physical_tables pt on pt.id = ts.physical_table_id
  where ts.id = p_table_session_id for update of ts;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_status <> 'OPEN' then raise exception using errcode = '55000', message = 'table session is not open for coins'; end if;
  if v_kind <> 'GENERAL' then raise exception using errcode = '55000', message = 'meeting sessions do not use coins'; end if;
  select mi.coin_redeem_cost, mi.name into v_cost, v_name
  from public.menu_items mi where mi.id = p_menu_item_id and mi.is_active and mi.coin_redeem_cost is not null;
  if not found then raise exception using errcode = '22023', message = 'menu item is not coin redeemable'; end if;
  v_options := private.normalize_set_options(p_menu_item_id, p_options);
  insert into public.orders(table_session_id, notes, idempotency_key, created_by_staff_id)
  values (p_table_session_id, '코인 교환', p_idempotency_key, p_staff_id) returning id into v_order_id;
  insert into public.order_items(
    order_id, menu_item_id, menu_name_snapshot, unit_price_snapshot, quantity,
    item_type, coin_earn_per_unit_snapshot, coin_redeem_cost_snapshot, option_snapshot
  ) values (v_order_id, p_menu_item_id, v_name, 0, p_quantity, 'COIN_REWARD', 0, v_cost, v_options)
  returning id into v_item_id;
  insert into public.coin_transactions(
    table_session_id, order_item_id, transaction_type, delta, item_quantity,
    reason, idempotency_key, created_by_staff_id
  ) values (
    p_table_session_id, v_item_id, 'REDEEM', (-v_cost * p_quantity)::smallint, p_quantity,
    '코인 메뉴 교환', p_idempotency_key, p_staff_id
  ) returning id into v_tx_id;
  update public.table_sessions set version = version + 1 where id = p_table_session_id;
  return query select v_order_id, v_item_id, v_tx_id, -v_cost * p_quantity, true;
end;
$$;

revoke all on function public.redeem_coins_with_options(uuid, uuid, smallint, jsonb, uuid, text) from public, anon, authenticated;
grant execute on function public.redeem_coins_with_options(uuid, uuid, smallint, jsonb, uuid, text) to service_role;

create or replace function public.redeem_coins(
  p_table_session_id uuid, p_menu_item_id uuid, p_quantity smallint,
  p_staff_id uuid, p_idempotency_key text
)
returns table(order_id uuid, order_item_id uuid, coin_transaction_id uuid, coin_delta integer, was_recorded boolean)
language sql security invoker set search_path = ''
as $$
  select * from public.redeem_coins_with_options(
    p_table_session_id, p_menu_item_id, p_quantity, null, p_staff_id, p_idempotency_key
  );
$$;

comment on column public.order_items.option_snapshot is
  'Immutable server-normalized A-set chicken or F-set dessert selection at order time.';
