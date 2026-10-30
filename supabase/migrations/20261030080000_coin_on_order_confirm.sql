-- Coin policy change: coins are earned when an order is confirmed, not when
-- food is served. Set 3C, single item 1C, liquor 1C per bottle (the menu's
-- coin_earn_per_unit snapshot). Free coupon liquor is reclaimed by the
-- existing checkout reclaim step; coin-reward items are not PAID and earn 0.
-- Ledger stays append-only: cancellations add CORRECTION rows, nothing is deleted.

-- Reclaim coins that a (partly) cancelled item no longer earns.
-- Net earned = EARN minus every CORRECTION on the item; anything above the
-- still-active quantity is reclaimed. Works for both old (serve-time) and new
-- (order-time) rows, and the balance may go negative.
create or replace function private.reclaim_cancelled_item_coins(
  p_order_item_id uuid, p_staff_id uuid, p_idempotency_key text
)
returns integer
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_session_id uuid;
  v_rate integer;
  v_active integer;
  v_net integer;
  v_reclaim integer;
begin
  select o.table_session_id, oi.coin_earn_per_unit_snapshot,
    case when o.status = 'CONFIRMED' then oi.quantity - oi.cancelled_quantity else 0 end
  into v_session_id, v_rate, v_active
  from public.order_items oi join public.orders o on o.id = oi.order_id
  where oi.id = p_order_item_id;
  if v_session_id is null or v_rate < 1 then return 0; end if;

  select coalesce(sum(case
      when ct.transaction_type = 'EARN' then ct.item_quantity
      when ct.transaction_type = 'CORRECTION' then -ct.item_quantity
      else 0 end), 0)::integer
  into v_net
  from public.coin_transactions ct where ct.order_item_id = p_order_item_id;

  v_reclaim := greatest(v_net - v_active, 0);
  if v_reclaim = 0 then return 0; end if;

  insert into public.coin_transactions(
    table_session_id, order_item_id, transaction_type, delta, item_quantity,
    reason, idempotency_key, created_by_staff_id
  ) values (
    v_session_id, p_order_item_id, 'CORRECTION', (-v_reclaim * v_rate)::smallint, v_reclaim::smallint,
    '주문 취소 코인 회수', p_idempotency_key, p_staff_id
  ) on conflict (idempotency_key) do nothing;
  return v_reclaim;
end;
$$;

revoke all on function private.reclaim_cancelled_item_coins(uuid, uuid, text) from public, anon, authenticated;
grant execute on function private.reclaim_cancelled_item_coins(uuid, uuid, text) to service_role;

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

create or replace function public.cancel_order(p_order_id uuid, p_staff_id uuid, p_reason text)
returns table(order_id uuid, was_cancelled boolean)
language plpgsql security invoker set search_path = ''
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
  select o.table_session_id into v_table_session_id from public.orders o where o.id = p_order_id;
  if not found then raise exception using errcode = 'P0002', message = 'order not found'; end if;
  select ts.status into v_session_status from public.table_sessions ts
  where ts.id = v_table_session_id for update;
  select o.status into v_order_status from public.orders o where o.id = p_order_id for update;
  if v_order_status = 'CANCELLED' then return query select p_order_id, false; return; end if;
  if v_session_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'table session is not open for cancellation';
  end if;
  if exists (
    select 1 from public.order_items oi join public.order_item_fulfillments f on f.order_item_id = oi.id
    where oi.order_id = p_order_id
  ) then raise exception using errcode = '55000', message = 'fulfilled order cancellation policy is unconfirmed'; end if;
  update public.orders set status = 'CANCELLED', cancelled_by_staff_id = p_staff_id,
    cancellation_reason = btrim(p_reason), cancelled_at = now()
  where id = p_order_id;
  perform private.reclaim_cancelled_item_coins(oi.id, p_staff_id, 'cancel-reclaim-order-' || oi.id::text)
  from public.order_items oi where oi.order_id = p_order_id;
  update public.table_sessions set version = version + 1 where id = v_table_session_id;
  return query select p_order_id, true;
end;
$$;

create or replace function public.cancel_order_items(
  p_table_session_id uuid, p_staff_id uuid, p_items jsonb,
  p_reason_code text, p_reason_detail text, p_idempotency_key text
)
returns table(cancellation_batch_id uuid, cancelled_line_count integer, cancelled_total_quantity integer, was_created boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status;
  v_items jsonb;
  v_detail text := nullif(btrim(p_reason_detail), '');
  v_batch uuid;
  v_existing_session uuid;
  v_existing_staff uuid;
  v_existing_reason text;
  v_existing_detail text;
  v_existing_items jsonb;
  v_lines integer;
  v_total integer;
begin
  if p_reason_code = 'OTHER' and v_detail is null then
    raise exception using errcode = '22023', message = 'other cancellation reason detail is required';
  end if;
  if p_reason_code not in ('WRONG_MENU','ACCIDENTAL_ADD','DUPLICATE_ORDER','CUSTOMER_REQUEST','SOLD_OUT','OTHER')
    or (v_detail is not null and length(v_detail) not between 2 and 200)
    or p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200
    or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) not between 1 and 50 then
    raise exception using errcode = '22023', message = 'invalid cancellation request';
  end if;
  if not exists (select 1 from public.staff where id = p_staff_id and is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  select jsonb_agg(jsonb_build_object('orderItemId',(x->>'orderItemId')::uuid,'quantity',(x->>'quantity')::smallint) order by x->>'orderItemId')
  into v_items from jsonb_array_elements(p_items) x;
  if v_items is null then raise exception using errcode = '22023', message = 'invalid cancellation item'; end if;

  select status into v_status from public.table_sessions where id = p_table_session_id for update;
  if v_status is null then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_status <> 'OPEN' then raise exception using errcode = '55000', message = 'table session is not open for cancellation'; end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('order-item-cancel:' || p_idempotency_key, 0));
  select id,table_session_id,cancelled_by_staff_id,reason_code,reason_detail,requested_items
  into v_batch,v_existing_session,v_existing_staff,v_existing_reason,v_existing_detail,v_existing_items
  from public.order_item_cancellation_batches where idempotency_key = p_idempotency_key;
  if v_batch is not null then
    if v_existing_session <> p_table_session_id or v_existing_staff <> p_staff_id
      or v_existing_reason <> p_reason_code or v_existing_detail is distinct from v_detail
      or v_existing_items <> v_items then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another cancellation request';
    end if;
    select count(*)::integer, coalesce(sum(quantity),0)::integer into v_lines,v_total
    from public.order_item_cancellations where batch_id=v_batch;
    return query select v_batch,v_lines,v_total,false; return;
  end if;

  perform 1 from public.order_items oi
  where oi.id in (select (x->>'orderItemId')::uuid from jsonb_array_elements(v_items) x)
  order by oi.id for update;

  if (select count(*) from public.order_items oi join public.orders o on o.id=oi.order_id
      where oi.id in (select (x->>'orderItemId')::uuid from jsonb_array_elements(v_items) x)
        and o.table_session_id=p_table_session_id and o.status='CONFIRMED' and oi.item_type='PAID')
      <> jsonb_array_length(v_items) then
    raise exception using errcode='22023', message='cancellation item is not an unpaid paid-menu item in this session';
  end if;

  if exists (
    with requested as (
      select (x->>'orderItemId')::uuid id,(x->>'quantity')::integer requested
      from jsonb_array_elements(v_items) x
    ), limits as (
      select oi.id, oi.quantity-oi.cancelled_quantity active, r.requested,
        case when mi.category='SET' then coalesce((
          select max(ceil(coalesce((select sum(f.quantity) from public.order_item_fulfillments f
            where f.order_item_id=oi.id and f.component_menu_item_id=case when mi.sku='SET-F' and component.sku='FOOD-019' then nullif(oi.option_snapshot->>'dessertMenuItemId','')::uuid else msc.component_menu_item_id end),0)::numeric / msc.quantity))::integer
          from public.menu_set_components msc join public.menu_items component on component.id=msc.component_menu_item_id
          where msc.set_menu_item_id=oi.menu_item_id
        ),0) else coalesce((select sum(f.quantity) from public.order_item_fulfillments f where f.order_item_id=oi.id and f.component_menu_item_id is null),0)::integer end must_keep,
        coalesce((select sum(ct.item_quantity) from public.coin_transactions ct where ct.order_item_id=oi.id and ct.transaction_type='EARN'),0)::integer earned,
        coalesce((select sum(coalesce(a.quantity,oi.quantity-oi.cancelled_quantity)) from public.benefit_allocations a join public.benefit_applications b on b.id=a.benefit_application_id where a.order_item_id=oi.id and b.revoked_at is null),0)::integer benefited
      from requested r join public.order_items oi on oi.id=r.id join public.orders o on o.id=oi.order_id join public.menu_items mi on mi.id=oi.menu_item_id
      where o.table_session_id=p_table_session_id and o.status='CONFIRMED' and oi.item_type='PAID'
    )
    select 1 from limits where requested > active-greatest(must_keep,benefited)
  ) then raise exception using errcode='55000', message='cancellation quantity exceeds unfulfilled quantity'; end if;

  insert into public.order_item_cancellation_batches(table_session_id,cancelled_by_staff_id,reason_code,reason_detail,requested_items,idempotency_key)
  values(p_table_session_id,p_staff_id,p_reason_code,v_detail,v_items,p_idempotency_key) returning id into v_batch;
  insert into public.order_item_cancellations(batch_id,order_item_id,quantity,active_quantity_before,active_quantity_after)
  select v_batch,oi.id,(x->>'quantity')::smallint,(oi.quantity-oi.cancelled_quantity)::smallint,(oi.quantity-oi.cancelled_quantity-(x->>'quantity')::smallint)::smallint
  from jsonb_array_elements(v_items) x join public.order_items oi on oi.id=(x->>'orderItemId')::uuid;
  update public.order_items oi set cancelled_quantity=cancelled_quantity+(x->>'quantity')::smallint
  from jsonb_array_elements(v_items) x where oi.id=(x->>'orderItemId')::uuid;
  perform private.reclaim_cancelled_item_coins(c.order_item_id, p_staff_id, 'cancel-reclaim-line-' || c.id::text)
  from public.order_item_cancellations c where c.batch_id = v_batch;
  update public.table_sessions set version=version+1 where id=p_table_session_id;
  select count(*)::integer,coalesce(sum(quantity),0)::integer into v_lines,v_total from public.order_item_cancellations where batch_id=v_batch;
  return query select v_batch,v_lines,v_total,true;
end;
$$;

create or replace function public.record_coin_issue(
  p_order_item_id uuid, p_quantity smallint, p_staff_id uuid, p_idempotency_key text
)
returns table(coin_transaction_id uuid, issued_quantity integer, coin_delta integer, was_recorded boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_order_id uuid; v_session_id uuid; v_status public.table_session_status; v_kind public.table_kind;
  v_order_status public.order_status; v_category public.menu_category; v_item_type public.order_item_type;
  v_rate integer; v_eligible integer; v_issued integer; v_tx_id uuid;
  v_existing_item_id uuid; v_existing_quantity integer; v_existing_delta integer;
begin
  if p_quantity is null or p_quantity < 1 or p_quantity > 99 then
    raise exception using errcode = '22023', message = 'invalid coin issue quantity';
  end if;
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ct.id, ct.order_item_id, ct.item_quantity, ct.delta
  into v_tx_id, v_existing_item_id, v_existing_quantity, v_existing_delta
  from public.coin_transactions ct where ct.idempotency_key = p_idempotency_key;
  if v_tx_id is not null then
    if v_existing_item_id <> p_order_item_id or v_existing_quantity <> p_quantity then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another coin transaction';
    end if;
    return query select v_tx_id, v_existing_quantity, v_existing_delta, false; return;
  end if;
  select oi.order_id, o.table_session_id into v_order_id, v_session_id
  from public.order_items oi join public.orders o on o.id = oi.order_id where oi.id = p_order_item_id;
  if not found then raise exception using errcode = 'P0002', message = 'order item not found'; end if;
  select ts.status, pt.kind into v_status, v_kind
  from public.table_sessions ts join public.physical_tables pt on pt.id = ts.physical_table_id
  where ts.id = v_session_id for update of ts;
  select o.status into v_order_status from public.orders o where o.id = v_order_id for update;
  select mi.category, oi.item_type, oi.coin_earn_per_unit_snapshot
  into v_category, v_item_type, v_rate
  from public.order_items oi join public.menu_items mi on mi.id = oi.menu_item_id
  where oi.id = p_order_item_id for update of oi;
  if v_status <> 'OPEN' then raise exception using errcode = '55000', message = 'table session is not open for coins'; end if;
  if v_kind <> 'GENERAL' then raise exception using errcode = '55000', message = 'meeting sessions do not use coins'; end if;
  if v_order_status <> 'CONFIRMED' or v_item_type <> 'PAID' or v_rate < 1 then
    raise exception using errcode = '55000', message = 'order item is not eligible for coin issue';
  end if;
  -- Coins are earned at order confirmation. This manual issue is only a
  -- correction tool (e.g. coupon bottles that became paid again after a
  -- checkout reopen): it may top up to the active quantity, minus bottles
  -- still covered by an active liquor coupon.
  select (oi.quantity - oi.cancelled_quantity) - coalesce((
      select sum(coalesce(a.quantity, oi.quantity - oi.cancelled_quantity))
      from public.benefit_allocations a
      join public.benefit_applications b on b.id = a.benefit_application_id
      where a.order_item_id = oi.id and b.revoked_at is null and b.benefit_type = 'MEMBER_DRINK_SERVICE'
    ), 0)
  into v_eligible
  from public.order_items oi where oi.id = p_order_item_id;
  select coalesce(sum(case
    when ct.transaction_type = 'EARN' then ct.item_quantity
    when ct.transaction_type = 'CORRECTION' then -ct.item_quantity
    else 0 end), 0)::integer
  into v_issued
  from public.coin_transactions ct
  where ct.order_item_id = p_order_item_id;
  if v_issued + p_quantity > v_eligible then
    raise exception using errcode = '22023', message = 'coin issue exceeds eligible quantity';
  end if;
  insert into public.coin_transactions(
    table_session_id, order_item_id, transaction_type, delta, item_quantity,
    reason, idempotency_key, created_by_staff_id
  ) values (
    v_session_id, p_order_item_id, 'EARN', (p_quantity * v_rate)::smallint, p_quantity,
    '코인 미지급 보정 지급', p_idempotency_key, p_staff_id
  ) returning id into v_tx_id;
  update public.table_sessions set version = version + 1 where id = v_session_id;
  return query select v_tx_id, p_quantity::integer, p_quantity * v_rate, true;
end;
$$;

-- Serving no longer earns coins. Kept as a pass-through so an older client
-- still calling it records the fulfillment without issuing anything.
create or replace function public.record_fulfillment_with_coins(
  p_order_item_id uuid, p_component_menu_item_id uuid, p_quantity smallint,
  p_staff_id uuid, p_idempotency_key text
)
returns table(fulfillment_id uuid, fulfilled_quantity integer, required_quantity integer, was_recorded boolean, coin_delta integer)
language sql
security invoker
set search_path = ''
as $$
  select f.fulfillment_id, f.fulfilled_quantity, f.required_quantity, f.was_recorded, 0
  from public.record_order_item_fulfillment(
    p_order_item_id, p_component_menu_item_id, p_quantity, p_staff_id, p_idempotency_key
  ) f;
$$;

revoke all on function public.record_fulfillment_with_coins(uuid,uuid,smallint,uuid,text) from public,anon,authenticated;
grant execute on function public.record_fulfillment_with_coins(uuid,uuid,smallint,uuid,text) to service_role;

-- Backfill: open tables (OPEN / CHECKOUT_PENDING) get the coins their
-- confirmed orders should already have under the new policy. Paid and
-- cancelled sessions are history and are left untouched. Quantities already
-- given away by an active 2-bottle coupon are excluded. Idempotent per item.
insert into public.coin_transactions(
  table_session_id, order_item_id, transaction_type, delta, item_quantity,
  reason, idempotency_key, created_by_staff_id
)
select x.table_session_id, x.id, 'EARN', (x.missing * x.rate)::smallint, x.missing::smallint,
  '정책 변경: 주문 확정 기준 코인 보정 지급', 'policy-backfill-' || x.id::text, x.created_by_staff_id
from (
  select o.table_session_id, oi.id, o.created_by_staff_id, oi.coin_earn_per_unit_snapshot as rate,
    (oi.quantity - oi.cancelled_quantity)
      - coalesce((
          select sum(coalesce(a.quantity, oi.quantity - oi.cancelled_quantity))
          from public.benefit_allocations a
          join public.benefit_applications b on b.id = a.benefit_application_id
          where a.order_item_id = oi.id and b.revoked_at is null and b.benefit_type = 'MEMBER_DRINK_SERVICE'
        ), 0)
      - coalesce((
          select sum(case when ct.transaction_type = 'EARN' then ct.item_quantity
                          when ct.transaction_type = 'CORRECTION' then -ct.item_quantity else 0 end)
          from public.coin_transactions ct where ct.order_item_id = oi.id
        ), 0) as missing
  from public.order_items oi
  join public.orders o on o.id = oi.order_id and o.status = 'CONFIRMED'
  join public.table_sessions ts on ts.id = o.table_session_id and ts.status in ('OPEN', 'CHECKOUT_PENDING')
  join public.physical_tables pt on pt.id = ts.physical_table_id and pt.kind = 'GENERAL'
  where oi.item_type = 'PAID' and oi.coin_earn_per_unit_snapshot > 0
) x
where x.missing > 0
on conflict (idempotency_key) do nothing;
