-- Phase 5: checkout, confirmed member benefit, and append-only coin ledger.
-- All state-changing functions are service-role-only and serialize on table_sessions.

alter table public.order_items
add column coin_earn_per_unit_snapshot smallint not null default 0
  check (coin_earn_per_unit_snapshot >= 0),
add column coin_redeem_cost_snapshot smallint
  check (coin_redeem_cost_snapshot is null or coin_redeem_cost_snapshot > 0);

update public.order_items oi
set coin_earn_per_unit_snapshot = case when oi.item_type = 'PAID' then mi.coin_earn_per_unit else 0 end,
    coin_redeem_cost_snapshot = case when oi.item_type = 'COIN_REWARD' then mi.coin_redeem_cost else null end
from public.menu_items mi
where mi.id = oi.menu_item_id;

alter table public.benefit_applications
add column idempotency_key text check (idempotency_key is null or length(idempotency_key) between 8 and 200),
add column revocation_reason text check (
  revocation_reason is null or length(btrim(revocation_reason)) between 2 and 200
);

create unique index benefit_applications_idempotency_idx
on public.benefit_applications(idempotency_key) where idempotency_key is not null;

create index benefit_allocations_order_item_idx on public.benefit_allocations(order_item_id);

alter table public.payments
add column payment_method text not null default 'BANK_TRANSFER' check (payment_method = 'BANK_TRANSFER'),
add column transfer_confirmed boolean not null default false,
add column table_session_version_snapshot integer not null default 1 check (table_session_version_snapshot > 0),
add constraint payments_completed_transfer_confirmed_check
  check (status <> 'COMPLETED' or transfer_confirmed);

create or replace function public.place_order(
  p_table_session_id uuid, p_staff_id uuid, p_items jsonb, p_notes text, p_idempotency_key text
)
returns table(order_id uuid, was_created boolean)
language plpgsql security invoker set search_path = ''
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
    return query select v_order_id, false;
    return;
  end if;
  select ts.status into v_session_status from public.table_sessions ts
  where ts.id = p_table_session_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_session_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'table session is not open for orders';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_items) item
    where jsonb_typeof(item) <> 'object'
      or coalesce(item ->> 'menu_item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
      or coalesce(item ->> 'quantity', '') !~ '^[1-9][0-9]?$'
  ) then raise exception using errcode = '22023', message = 'invalid order item'; end if;
  if exists (
    select 1 from jsonb_array_elements(p_items) item
    group by item ->> 'menu_item_id' having count(*) > 1
  ) then raise exception using errcode = '22023', message = 'duplicate menu item'; end if;
  select count(*)::integer into v_item_count
  from jsonb_array_elements(p_items) item
  join public.menu_items mi on mi.id = (item ->> 'menu_item_id')::uuid
  where mi.is_active;
  if v_item_count <> jsonb_array_length(p_items) then
    raise exception using errcode = '22023', message = 'inactive or unknown menu item';
  end if;
  insert into public.orders(table_session_id, notes, idempotency_key, created_by_staff_id)
  values (p_table_session_id, nullif(btrim(p_notes), ''), p_idempotency_key, p_staff_id)
  returning id into v_order_id;
  insert into public.order_items(
    order_id, menu_item_id, menu_name_snapshot, unit_price_snapshot, quantity,
    item_type, coin_earn_per_unit_snapshot
  )
  select v_order_id, mi.id, mi.name, mi.price, (item ->> 'quantity')::smallint,
    'PAID'::public.order_item_type, mi.coin_earn_per_unit
  from jsonb_array_elements(p_items) item
  join public.menu_items mi on mi.id = (item ->> 'menu_item_id')::uuid
  where mi.is_active;
  update public.table_sessions set version = version + 1 where id = p_table_session_id;
  return query select v_order_id, true;
exception when unique_violation then
  select o.id, o.table_session_id, o.created_by_staff_id
  into v_order_id, v_existing_session_id, v_existing_staff_id
  from public.orders o where o.idempotency_key = p_idempotency_key;
  if v_order_id is null or v_existing_session_id <> p_table_session_id or v_existing_staff_id <> p_staff_id then
    raise exception using errcode = '23505', message = 'idempotency key conflict';
  end if;
  return query select v_order_id, false;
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
  update public.table_sessions set version = version + 1 where id = v_table_session_id;
  return query select p_order_id, true;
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
  v_menu_category public.menu_category;
  v_item_quantity integer; v_cancelled_quantity integer; v_component_quantity integer;
  v_fulfilled integer; v_required integer; v_fulfillment_id uuid;
  v_existing_item_id uuid; v_existing_component_id uuid; v_existing_quantity integer;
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
  select oi.order_id, o.table_session_id into v_order_id, v_table_session_id
  from public.order_items oi join public.orders o on o.id = oi.order_id where oi.id = p_order_item_id;
  if not found then raise exception using errcode = 'P0002', message = 'order item not found'; end if;
  select ts.status into v_session_status from public.table_sessions ts
  where ts.id = v_table_session_id for update;
  select o.status into v_order_status from public.orders o where o.id = v_order_id for update;
  select mi.category, oi.quantity, oi.cancelled_quantity
  into v_menu_category, v_item_quantity, v_cancelled_quantity
  from public.order_items oi join public.menu_items mi on mi.id = oi.menu_item_id
  where oi.id = p_order_item_id for update of oi;
  if v_order_status <> 'CONFIRMED' then
    raise exception using errcode = '55000', message = 'cancelled order cannot be fulfilled';
  end if;
  if v_session_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'table session is not open for fulfillment';
  end if;
  select f.id, f.order_item_id, f.component_menu_item_id, f.quantity
  into v_fulfillment_id, v_existing_item_id, v_existing_component_id, v_existing_quantity
  from public.order_item_fulfillments f where f.idempotency_key = p_idempotency_key;
  if v_fulfillment_id is not null and (
    v_existing_item_id <> p_order_item_id
    or v_existing_component_id is distinct from p_component_menu_item_id
    or v_existing_quantity <> p_quantity
  ) then raise exception using errcode = '23505', message = 'idempotency key belongs to another fulfillment'; end if;
  if v_menu_category = 'SET' then
    if p_component_menu_item_id is null then
      raise exception using errcode = '22023', message = 'set fulfillment requires a component';
    end if;
    select msc.quantity into v_component_quantity
    from public.order_items oi join public.menu_set_components msc on msc.set_menu_item_id = oi.menu_item_id
    where oi.id = p_order_item_id and msc.component_menu_item_id = p_component_menu_item_id;
    if not found then raise exception using errcode = '22023', message = 'menu item is not a component of this set'; end if;
    v_required := (v_item_quantity - v_cancelled_quantity) * v_component_quantity;
  else
    if p_component_menu_item_id is not null then
      raise exception using errcode = '22023', message = 'non-set fulfillment cannot use a component';
    end if;
    v_required := v_item_quantity - v_cancelled_quantity;
  end if;
  select coalesce(sum(f.quantity), 0)::integer into v_fulfilled
  from public.order_item_fulfillments f
  where f.order_item_id = p_order_item_id
    and f.component_menu_item_id is not distinct from p_component_menu_item_id;
  if v_fulfillment_id is not null then
    return query select v_fulfillment_id, v_fulfilled, v_required, false; return;
  end if;
  if v_fulfilled + p_quantity > v_required then
    raise exception using errcode = '22023', message = 'fulfillment quantity exceeds remaining quantity';
  end if;
  insert into public.order_item_fulfillments(
    order_item_id, component_menu_item_id, quantity, fulfilled_by_staff_id, idempotency_key
  ) values (p_order_item_id, p_component_menu_item_id, p_quantity, p_staff_id, p_idempotency_key)
  returning id into v_fulfillment_id;
  update public.table_sessions set version = version + 1 where id = v_table_session_id;
  return query select v_fulfillment_id, v_fulfilled + p_quantity, v_required, true;
end;
$$;

create or replace function public.begin_checkout(p_table_session_id uuid, p_staff_id uuid)
returns table(table_session_id uuid, session_version integer, was_started boolean)
language plpgsql security invoker set search_path = ''
as $$
declare v_status public.table_session_status; v_kind public.table_kind; v_version integer;
begin
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ts.status, pt.kind, ts.version into v_status, v_kind, v_version
  from public.table_sessions ts join public.physical_tables pt on pt.id = ts.physical_table_id
  where ts.id = p_table_session_id for update of ts;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_kind <> 'GENERAL' then
    raise exception using errcode = '55000', message = 'meeting checkout is not available in phase 5';
  end if;
  if v_status = 'CHECKOUT_PENDING' then
    return query select p_table_session_id, v_version, false; return;
  end if;
  if v_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'table session cannot enter checkout';
  end if;
  if not exists (
    select 1 from public.orders o join public.order_items oi on oi.order_id = o.id
    where o.table_session_id = p_table_session_id and o.status = 'CONFIRMED'
      and oi.item_type = 'PAID' and oi.quantity > oi.cancelled_quantity
  ) then raise exception using errcode = '55000', message = 'checkout requires a paid order'; end if;
  update public.table_sessions set status = 'CHECKOUT_PENDING', version = version + 1
  where id = p_table_session_id returning version into v_version;
  return query select p_table_session_id, v_version, true;
end;
$$;

create or replace function public.reopen_checkout(p_table_session_id uuid, p_staff_id uuid, p_reason text)
returns table(table_session_id uuid, session_version integer, revoked_benefits integer)
language plpgsql security invoker set search_path = ''
as $$
declare v_status public.table_session_status; v_version integer; v_revoked integer;
begin
  if p_reason is null or length(btrim(p_reason)) not between 2 and 200 then
    raise exception using errcode = '22023', message = 'reopen reason must be between 2 and 200 characters';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ts.status into v_status from public.table_sessions ts where ts.id = p_table_session_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_status <> 'CHECKOUT_PENDING' then
    raise exception using errcode = '55000', message = 'table session is not waiting for checkout';
  end if;
  if exists (select 1 from public.payments p where p.table_session_id = p_table_session_id and p.status = 'COMPLETED') then
    raise exception using errcode = '55000', message = 'completed payment cannot be reopened';
  end if;
  update public.benefit_applications ba set revoked_at = now(), revoked_by_staff_id = p_staff_id,
    revocation_reason = btrim(p_reason)
  where ba.table_session_id = p_table_session_id and ba.revoked_at is null;
  get diagnostics v_revoked = row_count;
  update public.table_sessions set status = 'OPEN', version = version + 1
  where id = p_table_session_id returning version into v_version;
  return query select p_table_session_id, v_version, v_revoked;
end;
$$;

create or replace function public.apply_member_liquor_service(
  p_table_session_id uuid, p_staff_id uuid, p_idempotency_key text
)
returns table(benefit_application_id uuid, amount integer, coin_reclaim_warning integer, was_applied boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status; v_benefit_id uuid; v_existing_session_id uuid;
  v_selected_quantity integer; v_warning integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ba.id, ba.table_session_id into v_benefit_id, v_existing_session_id
  from public.benefit_applications ba where ba.idempotency_key = p_idempotency_key;
  if v_benefit_id is not null then
    if v_existing_session_id <> p_table_session_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another benefit';
    end if;
    select coalesce(sum(least(coalesce(earned.item_quantity, 0), bal.quantity)), 0)::integer into v_warning
    from public.benefit_allocations bal
    left join lateral (
      select sum(ct.item_quantity)::integer as item_quantity from public.coin_transactions ct
      where ct.order_item_id = bal.order_item_id and ct.transaction_type = 'EARN'
    ) earned on true
    where bal.benefit_application_id = v_benefit_id;
    return query select v_benefit_id, 10000, v_warning, false; return;
  end if;
  select ts.status into v_status from public.table_sessions ts where ts.id = p_table_session_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_status <> 'CHECKOUT_PENDING' then
    raise exception using errcode = '55000', message = 'benefit requires checkout pending';
  end if;
  if exists (
    select 1 from public.benefit_applications ba
    where ba.table_session_id = p_table_session_id
      and ba.benefit_type in ('MEMBER_PERCENT', 'MEMBER_DRINK_SERVICE') and ba.revoked_at is null
  ) then raise exception using errcode = '23505', message = 'member benefit already applied'; end if;
  select coalesce(sum(oi.quantity - oi.cancelled_quantity), 0)::integer into v_selected_quantity
  from public.orders o join public.order_items oi on oi.order_id = o.id
  join public.menu_items mi on mi.id = oi.menu_item_id
  where o.table_session_id = p_table_session_id and o.status = 'CONFIRMED'
    and oi.item_type = 'PAID' and mi.sku in ('ALCOHOL-SOJU', 'ALCOHOL-BEER');
  if v_selected_quantity < 2 then
    raise exception using errcode = '55000', message = 'two eligible liquor items are required';
  end if;
  insert into public.benefit_applications(
    table_session_id, benefit_type, amount, reason, applied_by_staff_id, idempotency_key
  ) values (
    p_table_session_id, 'MEMBER_DRINK_SERVICE', 10000,
    '회원 소주/맥주 합계 2병 서비스', p_staff_id, p_idempotency_key
  ) returning id into v_benefit_id;
  with eligible as (
    select oi.id, oi.quantity - oi.cancelled_quantity as available, o.created_at, oi.created_at as item_created_at
    from public.orders o join public.order_items oi on oi.order_id = o.id
    join public.menu_items mi on mi.id = oi.menu_item_id
    where o.table_session_id = p_table_session_id and o.status = 'CONFIRMED'
      and oi.item_type = 'PAID' and mi.sku in ('ALCOHOL-SOJU', 'ALCOHOL-BEER')
      and oi.quantity > oi.cancelled_quantity
    order by o.created_at, oi.created_at, oi.id
  ), allocated as (
    select id, least(available, greatest(0, 2 - coalesce(
      sum(available) over (order by created_at, item_created_at, id rows between unbounded preceding and 1 preceding), 0
    )))::smallint as quantity
    from eligible
  )
  insert into public.benefit_allocations(benefit_application_id, order_item_id, quantity, amount)
  select v_benefit_id, id, quantity, quantity * 5000 from allocated where quantity > 0;
  select coalesce(sum(least(coalesce(earned.item_quantity, 0), bal.quantity)), 0)::integer into v_warning
  from public.benefit_allocations bal
  left join lateral (
    select sum(ct.item_quantity)::integer as item_quantity from public.coin_transactions ct
    where ct.order_item_id = bal.order_item_id and ct.transaction_type = 'EARN'
  ) earned on true
  where bal.benefit_application_id = v_benefit_id;
  update public.table_sessions set version = version + 1 where id = p_table_session_id;
  return query select v_benefit_id, 10000, v_warning, true;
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
  if v_category = 'SET' then
    select coalesce(min(component_fulfilled / msc.quantity), 0)::integer into v_eligible
    from public.menu_set_components msc
    left join lateral (
      select coalesce(sum(f.quantity), 0)::integer as component_fulfilled
      from public.order_item_fulfillments f
      where f.order_item_id = p_order_item_id and f.component_menu_item_id = msc.component_menu_item_id
    ) fulfilled on true
    where msc.set_menu_item_id = (select oi.menu_item_id from public.order_items oi where oi.id = p_order_item_id);
  else
    select coalesce(sum(f.quantity), 0)::integer into v_eligible
    from public.order_item_fulfillments f
    where f.order_item_id = p_order_item_id and f.component_menu_item_id is null;
  end if;
  select coalesce(sum(ct.item_quantity), 0)::integer into v_issued
  from public.coin_transactions ct
  where ct.order_item_id = p_order_item_id and ct.transaction_type = 'EARN';
  if v_issued + p_quantity > v_eligible then
    raise exception using errcode = '22023', message = 'coin issue exceeds fulfilled quantity';
  end if;
  insert into public.coin_transactions(
    table_session_id, order_item_id, transaction_type, delta, item_quantity,
    reason, idempotency_key, created_by_staff_id
  ) values (
    v_session_id, p_order_item_id, 'EARN', (p_quantity * v_rate)::smallint, p_quantity,
    '제공 완료 수량 코인 지급', p_idempotency_key, p_staff_id
  ) returning id into v_tx_id;
  update public.table_sessions set version = version + 1 where id = v_session_id;
  return query select v_tx_id, p_quantity::integer, p_quantity * v_rate, true;
end;
$$;

create or replace function public.adjust_coins(
  p_table_session_id uuid, p_delta smallint, p_reason text, p_staff_id uuid, p_idempotency_key text
)
returns table(coin_transaction_id uuid, coin_delta integer, was_recorded boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status; v_kind public.table_kind; v_tx_id uuid;
  v_existing_session_id uuid; v_existing_delta integer;
begin
  if p_delta is null or p_delta = 0 then raise exception using errcode = '22023', message = 'coin adjustment cannot be zero'; end if;
  if p_reason is null or length(btrim(p_reason)) not between 2 and 200 then
    raise exception using errcode = '22023', message = 'coin adjustment reason must be between 2 and 200 characters';
  end if;
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ct.id, ct.table_session_id, ct.delta into v_tx_id, v_existing_session_id, v_existing_delta
  from public.coin_transactions ct where ct.idempotency_key = p_idempotency_key;
  if v_tx_id is not null then
    if v_existing_session_id <> p_table_session_id or v_existing_delta <> p_delta then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another coin transaction';
    end if;
    return query select v_tx_id, v_existing_delta, false; return;
  end if;
  select ts.status, pt.kind into v_status, v_kind
  from public.table_sessions ts join public.physical_tables pt on pt.id = ts.physical_table_id
  where ts.id = p_table_session_id for update of ts;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_status <> 'OPEN' then raise exception using errcode = '55000', message = 'table session is not open for coins'; end if;
  if v_kind <> 'GENERAL' then raise exception using errcode = '55000', message = 'meeting sessions do not use coins'; end if;
  insert into public.coin_transactions(table_session_id, transaction_type, delta, reason, idempotency_key, created_by_staff_id)
  values (p_table_session_id, 'ADJUST', p_delta, btrim(p_reason), p_idempotency_key, p_staff_id)
  returning id into v_tx_id;
  update public.table_sessions set version = version + 1 where id = p_table_session_id;
  return query select v_tx_id, p_delta::integer, true;
end;
$$;

create or replace function public.redeem_coins(
  p_table_session_id uuid, p_menu_item_id uuid, p_quantity smallint,
  p_staff_id uuid, p_idempotency_key text
)
returns table(order_id uuid, order_item_id uuid, coin_transaction_id uuid, coin_delta integer, was_recorded boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status; v_kind public.table_kind; v_cost integer; v_name text;
  v_order_id uuid; v_item_id uuid; v_tx_id uuid; v_existing_session_id uuid;
  v_existing_quantity integer; v_existing_delta integer;
begin
  if p_quantity is null or p_quantity < 1 or p_quantity > 99 then
    raise exception using errcode = '22023', message = 'invalid redemption quantity';
  end if;
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ct.id, ct.table_session_id, ct.order_item_id, ct.item_quantity, ct.delta, oi.order_id
  into v_tx_id, v_existing_session_id, v_item_id, v_existing_quantity, v_existing_delta, v_order_id
  from public.coin_transactions ct join public.order_items oi on oi.id = ct.order_item_id
  where ct.idempotency_key = p_idempotency_key;
  if v_tx_id is not null then
    if v_existing_session_id <> p_table_session_id or v_existing_quantity <> p_quantity then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another coin transaction';
    end if;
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
  insert into public.orders(table_session_id, notes, idempotency_key, created_by_staff_id)
  values (p_table_session_id, '코인 교환', p_idempotency_key, p_staff_id) returning id into v_order_id;
  insert into public.order_items(
    order_id, menu_item_id, menu_name_snapshot, unit_price_snapshot, quantity,
    item_type, coin_earn_per_unit_snapshot, coin_redeem_cost_snapshot
  ) values (v_order_id, p_menu_item_id, v_name, 0, p_quantity, 'COIN_REWARD', 0, v_cost)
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

create or replace function public.complete_checkout(
  p_table_session_id uuid, p_expected_version integer, p_transfer_confirmed boolean,
  p_staff_id uuid, p_idempotency_key text
)
returns table(
  payment_id uuid, gross_amount integer, member_discount_amount integer,
  collected_amount integer, owner_share_amount integer, was_completed boolean
)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status; v_version integer; v_kind public.table_kind;
  v_payment_id uuid; v_existing_session_id uuid; v_gross integer; v_member integer;
  v_manual integer; v_collected integer; v_owner integer; v_coin_balance integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if p_transfer_confirmed is distinct from true then
    raise exception using errcode = '22023', message = 'bank transfer confirmation is required';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select p.id, p.table_session_id, p.gross_amount, p.member_discount_amount,
    p.collected_amount, p.owner_share_amount
  into v_payment_id, v_existing_session_id, v_gross, v_member, v_collected, v_owner
  from public.payments p where p.idempotency_key = p_idempotency_key;
  if v_payment_id is not null then
    if v_existing_session_id <> p_table_session_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another payment';
    end if;
    return query select v_payment_id, v_gross, v_member, v_collected, v_owner, false; return;
  end if;
  select ts.status, ts.version, pt.kind into v_status, v_version, v_kind
  from public.table_sessions ts join public.physical_tables pt on pt.id = ts.physical_table_id
  where ts.id = p_table_session_id for update of ts;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_status <> 'CHECKOUT_PENDING' then
    raise exception using errcode = '55000', message = 'table session is not waiting for checkout';
  end if;
  if v_kind <> 'GENERAL' then
    raise exception using errcode = '55000', message = 'meeting checkout is not available in phase 5';
  end if;
  if v_version <> p_expected_version then
    raise exception using errcode = '40001', message = 'table session changed during checkout';
  end if;
  perform 1 from public.orders o where o.table_session_id = p_table_session_id order by o.id for update;
  perform 1 from public.order_items oi join public.orders o on o.id = oi.order_id
  where o.table_session_id = p_table_session_id order by oi.id for update of oi;
  select coalesce(sum(oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)), 0)::integer into v_gross
  from public.orders o join public.order_items oi on oi.order_id = o.id
  where o.table_session_id = p_table_session_id and o.status = 'CONFIRMED' and oi.item_type = 'PAID';
  select
    coalesce(sum(ba.amount) filter (where ba.benefit_type in ('MEMBER_PERCENT', 'MEMBER_DRINK_SERVICE')), 0)::integer,
    coalesce(sum(ba.amount) filter (where ba.benefit_type = 'MANUAL_AMOUNT'), 0)::integer
  into v_member, v_manual
  from public.benefit_applications ba
  where ba.table_session_id = p_table_session_id and ba.revoked_at is null;
  v_collected := v_gross - v_member - v_manual;
  if v_collected < 0 then raise exception using errcode = '22023', message = 'discount exceeds gross amount'; end if;
  v_owner := (v_gross * 50) / 100;
  select coalesce(sum(ct.delta), 0)::integer into v_coin_balance
  from public.coin_transactions ct where ct.table_session_id = p_table_session_id;
  insert into public.payments(
    table_session_id, status, gross_amount, member_discount_amount, manual_discount_amount,
    collected_amount, settlement_base_amount, owner_share_amount, settlement_policy_snapshot,
    idempotency_key, completed_by_staff_id, payment_method, transfer_confirmed,
    table_session_version_snapshot
  ) values (
    p_table_session_id, 'COMPLETED', v_gross, v_member, v_manual, v_collected, v_gross, v_owner,
    jsonb_build_object(
      'general_owner_share_percent', 50, 'general_owner_share_basis', 'GROSS_BEFORE_DISCOUNT',
      'coin_balance_at_checkout', v_coin_balance, 'coin_reward_settlement', 'UNCONFIRMED',
      'manual_discount_settlement', 'UNCONFIRMED'
    ),
    p_idempotency_key, p_staff_id, 'BANK_TRANSFER', true, v_version
  ) returning id into v_payment_id;
  update public.table_sessions set status = 'CLOSED', closed_by_staff_id = p_staff_id,
    closed_at = now(), version = version + 1 where id = p_table_session_id;
  return query select v_payment_id, v_gross, v_member, v_collected, v_owner, true;
exception when unique_violation then
  select p.id, p.table_session_id, p.gross_amount, p.member_discount_amount,
    p.collected_amount, p.owner_share_amount
  into v_payment_id, v_existing_session_id, v_gross, v_member, v_collected, v_owner
  from public.payments p where p.idempotency_key = p_idempotency_key;
  if v_payment_id is null or v_existing_session_id <> p_table_session_id then
    raise exception using errcode = '23505', message = 'payment already completed';
  end if;
  return query select v_payment_id, v_gross, v_member, v_collected, v_owner, false;
end;
$$;

revoke all on function public.place_order(uuid, uuid, jsonb, text, text) from public, anon, authenticated;
revoke all on function public.cancel_order(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.record_order_item_fulfillment(uuid, uuid, smallint, uuid, text) from public, anon, authenticated;
revoke all on function public.begin_checkout(uuid, uuid) from public, anon, authenticated;
revoke all on function public.reopen_checkout(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.apply_member_liquor_service(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.record_coin_issue(uuid, smallint, uuid, text) from public, anon, authenticated;
revoke all on function public.adjust_coins(uuid, smallint, text, uuid, text) from public, anon, authenticated;
revoke all on function public.redeem_coins(uuid, uuid, smallint, uuid, text) from public, anon, authenticated;
revoke all on function public.complete_checkout(uuid, integer, boolean, uuid, text) from public, anon, authenticated;

grant execute on function public.place_order(uuid, uuid, jsonb, text, text) to service_role;
grant execute on function public.cancel_order(uuid, uuid, text) to service_role;
grant execute on function public.record_order_item_fulfillment(uuid, uuid, smallint, uuid, text) to service_role;
grant execute on function public.begin_checkout(uuid, uuid) to service_role;
grant execute on function public.reopen_checkout(uuid, uuid, text) to service_role;
grant execute on function public.apply_member_liquor_service(uuid, uuid, text) to service_role;
grant execute on function public.record_coin_issue(uuid, smallint, uuid, text) to service_role;
grant execute on function public.adjust_coins(uuid, smallint, text, uuid, text) to service_role;
grant execute on function public.redeem_coins(uuid, uuid, smallint, uuid, text) to service_role;
grant execute on function public.complete_checkout(uuid, integer, boolean, uuid, text) to service_role;

comment on function public.begin_checkout(uuid, uuid) is
  'Locks a general table session for phase 5 checkout and blocks order, fulfillment, and coin mutations.';
comment on function public.complete_checkout(uuid, integer, boolean, uuid, text) is
  'Atomically revalidates version and totals, records bank transfer, and closes the session.';
