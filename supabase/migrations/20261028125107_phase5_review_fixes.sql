-- Phase 5 review fixes: confirmed member discount, auditable physical coin
-- reclaim, and separation of customer payment from provisional settlement.

alter table public.benefit_applications
add column coin_reclaim_required_quantity smallint not null default 0
  check (coin_reclaim_required_quantity >= 0);

alter table public.coin_transactions
add column benefit_application_id uuid
  references public.benefit_applications(id) on delete restrict;

create index coin_transactions_benefit_application_idx
on public.coin_transactions(benefit_application_id)
where benefit_application_id is not null;

create table public.benefit_coin_reclaims (
  id uuid primary key default gen_random_uuid(),
  benefit_application_id uuid not null unique
    references public.benefit_applications(id) on delete restrict,
  quantity smallint not null check (quantity > 0),
  confirmed_by_staff_id uuid not null references public.staff(id) on delete restrict,
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  confirmed_at timestamptz not null default now()
);

create index benefit_coin_reclaims_staff_idx
on public.benefit_coin_reclaims(confirmed_by_staff_id);

alter table public.benefit_coin_reclaims enable row level security;
revoke all on table public.benefit_coin_reclaims from public, anon, authenticated;
grant select on table public.benefit_coin_reclaims to authenticated;
grant all on table public.benefit_coin_reclaims to service_role;

create policy "verified operators can read"
on public.benefit_coin_reclaims for select to authenticated
using ((select private.is_active_staff()) or (select private.is_admin()));

alter table public.payments
add column settlement_status text not null default 'PROVISIONAL'
  check (settlement_status in ('PROVISIONAL', 'FINALIZED')),
add column settlement_finalized_at timestamptz,
add constraint payments_settlement_finalized_check check (
  (settlement_status = 'FINALIZED') = (settlement_finalized_at is not null)
);

update public.app_settings
set value = '{"mode":"FLOOR_TO_WON","percent":10,"eligible_item_type":"PAID","responsibility":"CLUB_FULL"}'::jsonb,
    status = 'CONFIRMED',
    updated_at = now()
where key = 'member_discount_rounding';

create or replace function public.apply_member_percent_discount(
  p_table_session_id uuid, p_staff_id uuid, p_idempotency_key text
)
returns table(benefit_application_id uuid, amount integer, was_applied boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status;
  v_benefit_id uuid;
  v_existing_session_id uuid;
  v_existing_amount integer;
  v_gross integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  select ba.id, ba.table_session_id, ba.amount
  into v_benefit_id, v_existing_session_id, v_existing_amount
  from public.benefit_applications ba
  where ba.idempotency_key = p_idempotency_key;
  if v_benefit_id is not null then
    if v_existing_session_id <> p_table_session_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another benefit';
    end if;
    return query select v_benefit_id, v_existing_amount, false;
    return;
  end if;

  select ts.status into v_status
  from public.table_sessions ts
  where ts.id = p_table_session_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'table session not found';
  end if;
  if v_status <> 'CHECKOUT_PENDING' then
    raise exception using errcode = '55000', message = 'benefit requires checkout pending';
  end if;
  if exists (
    select 1 from public.benefit_applications ba
    where ba.table_session_id = p_table_session_id
      and ba.benefit_type in ('MEMBER_PERCENT', 'MEMBER_DRINK_SERVICE')
      and ba.revoked_at is null
  ) then
    raise exception using errcode = '23505', message = 'member benefit already applied';
  end if;

  select coalesce(sum(oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)), 0)::integer
  into v_gross
  from public.orders o
  join public.order_items oi on oi.order_id = o.id
  where o.table_session_id = p_table_session_id
    and o.status = 'CONFIRMED'
    and oi.item_type = 'PAID';
  if v_gross <= 0 then
    raise exception using errcode = '55000', message = 'member discount requires a paid order';
  end if;

  -- Integer division deliberately floors any fractional won.
  v_existing_amount := (v_gross * 10) / 100;
  insert into public.benefit_applications(
    table_session_id, benefit_type, amount, reason, applied_by_staff_id, idempotency_key
  ) values (
    p_table_session_id, 'MEMBER_PERCENT', v_existing_amount,
    '회원 유료 주문금액 10% 할인(원 미만 버림, 동아리 전액 부담)',
    p_staff_id, p_idempotency_key
  ) returning id into v_benefit_id;

  update public.table_sessions
  set version = version + 1
  where id = p_table_session_id;

  return query select v_benefit_id, v_existing_amount, true;
end;
$$;

create or replace function public.apply_member_liquor_service(
  p_table_session_id uuid, p_staff_id uuid, p_idempotency_key text
)
returns table(benefit_application_id uuid, amount integer, coin_reclaim_warning integer, was_applied boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status;
  v_benefit_id uuid;
  v_existing_session_id uuid;
  v_selected_quantity integer;
  v_reclaim_required integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  select ba.id, ba.table_session_id, ba.coin_reclaim_required_quantity
  into v_benefit_id, v_existing_session_id, v_reclaim_required
  from public.benefit_applications ba
  where ba.idempotency_key = p_idempotency_key;
  if v_benefit_id is not null then
    if v_existing_session_id <> p_table_session_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another benefit';
    end if;
    return query select v_benefit_id, 10000, v_reclaim_required, false;
    return;
  end if;

  select ts.status into v_status
  from public.table_sessions ts
  where ts.id = p_table_session_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'table session not found';
  end if;
  if v_status <> 'CHECKOUT_PENDING' then
    raise exception using errcode = '55000', message = 'benefit requires checkout pending';
  end if;
  if exists (
    select 1 from public.benefit_applications ba
    where ba.table_session_id = p_table_session_id
      and ba.benefit_type in ('MEMBER_PERCENT', 'MEMBER_DRINK_SERVICE')
      and ba.revoked_at is null
  ) then
    raise exception using errcode = '23505', message = 'member benefit already applied';
  end if;

  select coalesce(sum(oi.quantity - oi.cancelled_quantity), 0)::integer
  into v_selected_quantity
  from public.orders o
  join public.order_items oi on oi.order_id = o.id
  join public.menu_items mi on mi.id = oi.menu_item_id
  where o.table_session_id = p_table_session_id
    and o.status = 'CONFIRMED'
    and oi.item_type = 'PAID'
    and mi.sku in ('ALCOHOL-SOJU', 'ALCOHOL-BEER');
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
    select oi.id, oi.quantity - oi.cancelled_quantity as available,
      o.created_at, oi.created_at as item_created_at
    from public.orders o
    join public.order_items oi on oi.order_id = o.id
    join public.menu_items mi on mi.id = oi.menu_item_id
    where o.table_session_id = p_table_session_id
      and o.status = 'CONFIRMED'
      and oi.item_type = 'PAID'
      and mi.sku in ('ALCOHOL-SOJU', 'ALCOHOL-BEER')
      and oi.quantity > oi.cancelled_quantity
    order by o.created_at, oi.created_at, oi.id
  ), allocated as (
    select id, least(available, greatest(0, 2 - coalesce(
      sum(available) over (
        order by created_at, item_created_at, id
        rows between unbounded preceding and 1 preceding
      ), 0
    )))::smallint as quantity
    from eligible
  )
  insert into public.benefit_allocations(benefit_application_id, order_item_id, quantity, amount)
  select v_benefit_id, id, quantity, quantity * 5000
  from allocated
  where quantity > 0;

  select coalesce(sum(least(greatest(coalesce(ledger.net_issued, 0), 0), bal.quantity)), 0)::integer
  into v_reclaim_required
  from public.benefit_allocations bal
  left join lateral (
    select coalesce(sum(case
      when ct.transaction_type = 'EARN' then ct.item_quantity
      when ct.transaction_type = 'CORRECTION' and ct.benefit_application_id is not null then -ct.item_quantity
      else 0 end), 0)::integer as net_issued
    from public.coin_transactions ct
    where ct.order_item_id = bal.order_item_id
  ) ledger on true
  where bal.benefit_application_id = v_benefit_id;

  update public.benefit_applications
  set coin_reclaim_required_quantity = v_reclaim_required
  where id = v_benefit_id;

  update public.table_sessions
  set version = version + 1
  where id = p_table_session_id;

  return query select v_benefit_id, 10000, v_reclaim_required, true;
end;
$$;

create or replace function public.confirm_member_liquor_coin_reclaim(
  p_benefit_application_id uuid, p_staff_id uuid, p_idempotency_key text
)
returns table(reclaim_id uuid, reclaimed_quantity integer, was_confirmed boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_reclaim_id uuid;
  v_existing_benefit_id uuid;
  v_existing_quantity integer;
  v_session_id uuid;
  v_status public.table_session_status;
  v_type public.benefit_type;
  v_revoked_at timestamptz;
  v_required integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  select r.id, r.benefit_application_id, r.quantity
  into v_reclaim_id, v_existing_benefit_id, v_existing_quantity
  from public.benefit_coin_reclaims r
  where r.idempotency_key = p_idempotency_key;
  if v_reclaim_id is not null then
    if v_existing_benefit_id <> p_benefit_application_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another coin reclaim';
    end if;
    return query select v_reclaim_id, v_existing_quantity, false;
    return;
  end if;

  select ba.table_session_id into v_session_id
  from public.benefit_applications ba
  where ba.id = p_benefit_application_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'benefit application not found';
  end if;

  -- All checkout mutations lock the session first, then child rows. Keeping the
  -- same order prevents a reclaim/reopen deadlock.
  select ts.status into v_status
  from public.table_sessions ts
  where ts.id = v_session_id
  for update;

  select ba.benefit_type, ba.revoked_at, ba.coin_reclaim_required_quantity
  into v_type, v_revoked_at, v_required
  from public.benefit_applications ba
  where ba.id = p_benefit_application_id
    and ba.table_session_id = v_session_id
  for update;
  if v_type <> 'MEMBER_DRINK_SERVICE' or v_revoked_at is not null then
    raise exception using errcode = '55000', message = 'active liquor benefit is required';
  end if;
  if v_status <> 'CHECKOUT_PENDING' then
    raise exception using errcode = '55000', message = 'coin reclaim confirmation requires checkout pending';
  end if;
  if v_required < 1 then
    raise exception using errcode = '55000', message = 'no physical coin reclaim is required';
  end if;
  if exists (
    select 1 from public.benefit_coin_reclaims r
    where r.benefit_application_id = p_benefit_application_id
  ) then
    raise exception using errcode = '23505', message = 'physical coin reclaim already confirmed';
  end if;

  insert into public.benefit_coin_reclaims(
    benefit_application_id, quantity, confirmed_by_staff_id, idempotency_key
  ) values (
    p_benefit_application_id, v_required, p_staff_id, p_idempotency_key
  ) returning id into v_reclaim_id;

  -- Append-only corrections preserve the original issue and the later physical reclaim.
  with allocation_net as (
    select bal.order_item_id, bal.quantity,
      oi.coin_earn_per_unit_snapshot as rate,
      least(greatest(coalesce(sum(case
        when ct.transaction_type = 'EARN' then ct.item_quantity
        when ct.transaction_type = 'CORRECTION' and ct.benefit_application_id is not null then -ct.item_quantity
        else 0 end), 0), 0), bal.quantity)::smallint as reclaim_quantity
    from public.benefit_allocations bal
    join public.order_items oi on oi.id = bal.order_item_id
    left join public.coin_transactions ct on ct.order_item_id = bal.order_item_id
    where bal.benefit_application_id = p_benefit_application_id
    group by bal.order_item_id, bal.quantity, oi.coin_earn_per_unit_snapshot
  )
  insert into public.coin_transactions(
    table_session_id, order_item_id, benefit_application_id, transaction_type,
    delta, item_quantity, reason, idempotency_key, created_by_staff_id
  )
  select v_session_id, an.order_item_id, p_benefit_application_id, 'CORRECTION',
    (-an.reclaim_quantity * an.rate)::smallint, an.reclaim_quantity,
    '주류 서비스 쿠폰 실물 코인 회수',
    'reclaim-' || md5(p_idempotency_key || ':' || an.order_item_id::text), p_staff_id
  from allocation_net an
  where an.reclaim_quantity > 0;

  update public.table_sessions
  set version = version + 1
  where id = v_session_id;

  return query select v_reclaim_id, v_required, true;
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
  select coalesce(sum(case
    when ct.transaction_type = 'EARN' then ct.item_quantity
    when ct.transaction_type = 'CORRECTION' and ct.benefit_application_id is not null then -ct.item_quantity
    else 0 end), 0)::integer
  into v_issued
  from public.coin_transactions ct
  where ct.order_item_id = p_order_item_id;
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
  v_member_percent integer;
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
  if exists (
    select 1
    from public.benefit_applications ba
    where ba.table_session_id = p_table_session_id
      and ba.benefit_type = 'MEMBER_DRINK_SERVICE'
      and ba.revoked_at is null
      and ba.coin_reclaim_required_quantity > coalesce((
        select sum(r.quantity)::integer
        from public.benefit_coin_reclaims r
        where r.benefit_application_id = ba.id
      ), 0)
  ) then
    raise exception using errcode = '55000', message = 'physical coin reclaim confirmation is required';
  end if;

  perform 1 from public.orders o where o.table_session_id = p_table_session_id order by o.id for update;
  perform 1 from public.order_items oi join public.orders o on o.id = oi.order_id
  where o.table_session_id = p_table_session_id order by oi.id for update of oi;
  select coalesce(sum(oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)), 0)::integer into v_gross
  from public.orders o join public.order_items oi on oi.order_id = o.id
  where o.table_session_id = p_table_session_id and o.status = 'CONFIRMED' and oi.item_type = 'PAID';
  select
    coalesce(sum(ba.amount) filter (where ba.benefit_type in ('MEMBER_PERCENT', 'MEMBER_DRINK_SERVICE')), 0)::integer,
    coalesce(sum(ba.amount) filter (where ba.benefit_type = 'MANUAL_AMOUNT'), 0)::integer,
    coalesce(sum(ba.amount) filter (where ba.benefit_type = 'MEMBER_PERCENT'), 0)::integer
  into v_member, v_manual, v_member_percent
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
    table_session_version_snapshot, settlement_status
  ) values (
    p_table_session_id, 'COMPLETED', v_gross, v_member, v_manual, v_collected, v_gross, v_owner,
    jsonb_build_object(
      'customer_payment_status', 'COMPLETED',
      'settlement_status', 'PROVISIONAL',
      'general_owner_share_percent', 50,
      'general_owner_share_basis', 'GROSS_BEFORE_DISCOUNT',
      'paid_sales_owner_share_amount', v_owner,
      'member_percent_discount_amount', v_member_percent,
      'member_discount_responsibility', case when v_member_percent > 0 then 'CLUB_FULL' else 'NOT_APPLICABLE' end,
      'coin_balance_at_checkout', v_coin_balance,
      'coin_reward_settlement', 'UNCONFIRMED',
      'meeting_settlement', 'UNCONFIRMED',
      'manual_discount_settlement', 'UNCONFIRMED'
    ),
    p_idempotency_key, p_staff_id, 'BANK_TRANSFER', true, v_version, 'PROVISIONAL'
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

revoke all on function public.apply_member_percent_discount(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.confirm_member_liquor_coin_reclaim(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.apply_member_percent_discount(uuid, uuid, text) to service_role;
grant execute on function public.confirm_member_liquor_coin_reclaim(uuid, uuid, text) to service_role;

comment on table public.benefit_coin_reclaims is
  'Append-only staff attestations that physical coins were actually reclaimed for an active liquor benefit.';
comment on column public.payments.settlement_status is
  'Customer payment completes independently; owner settlement remains provisional until a later approved phase.';
