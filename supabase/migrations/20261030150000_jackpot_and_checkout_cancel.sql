-- 1) Jackpot 777: every confirmed soju and bottled beer (5,000원 items) on the
--    bill becomes free. It stacks with the member 10% discount (10% is taken
--    from what is left after the jackpot) but not with the member 2-bottle
--    liquor service, which would discount the same bottles twice.
-- 2) Cancelling menu lines from the checkout screen.
--
-- Additive only: no existing row is changed. Existing payments get
-- jackpot_discount_amount = 0.

alter type public.benefit_type add value if not exists 'JACKPOT_777';

alter table public.payments
  add column jackpot_discount_amount integer not null default 0 check (jackpot_discount_amount >= 0),
  add constraint payments_discounts_within_gross_check
    check (member_discount_amount + manual_discount_amount + jackpot_discount_amount <= gross_amount);

-- Soju + bottled beer still owed on a session (confirmed, paid, not cancelled).
create or replace function private.jackpot_liquor_amount(p_table_session_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce(sum(oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)), 0)::integer
  from public.orders o
  join public.order_items oi on oi.order_id = o.id
  join public.menu_items mi on mi.id = oi.menu_item_id
  where o.table_session_id = p_table_session_id and o.status = 'CONFIRMED'
    and oi.item_type = 'PAID' and mi.sku in ('ALCOHOL-SOJU', 'ALCOHOL-BEER')
$$;

create or replace function private.active_jackpot_amount(p_table_session_id uuid)
returns integer language sql stable security definer set search_path = '' as $$
  select coalesce(sum(ba.amount), 0)::integer from public.benefit_applications ba
  where ba.table_session_id = p_table_session_id and ba.revoked_at is null
    and ba.benefit_type::text = 'JACKPOT_777'
$$;

revoke all on function private.jackpot_liquor_amount(uuid) from public, anon, authenticated;
revoke all on function private.active_jackpot_amount(uuid) from public, anon, authenticated;
grant execute on function private.jackpot_liquor_amount(uuid) to service_role;
grant execute on function private.active_jackpot_amount(uuid) to service_role;

-- The 2-bottle liquor service and the jackpot never apply together.
create or replace function private.guard_jackpot_liquor_service()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.revoked_at is null and new.benefit_type::text = 'MEMBER_DRINK_SERVICE'
     and private.active_jackpot_amount(new.table_session_id) > 0 then
    raise exception using errcode = '55000', message = 'jackpot already covers soju and beer';
  end if;
  if new.revoked_at is null and new.benefit_type::text = 'JACKPOT_777' and exists (
    select 1 from public.benefit_applications ba
    where ba.table_session_id = new.table_session_id and ba.revoked_at is null
      and ba.benefit_type = 'MEMBER_DRINK_SERVICE'
  ) then
    raise exception using errcode = '55000', message = 'jackpot cannot combine with liquor service';
  end if;
  return new;
end;
$$;

create trigger benefit_applications_jackpot_guard
before insert on public.benefit_applications
for each row execute function private.guard_jackpot_liquor_service();

create or replace function public.apply_jackpot_777(
  p_table_session_id uuid, p_staff_id uuid, p_idempotency_key text
)
returns table(benefit_application_id uuid, amount integer, was_applied boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status;
  v_kind public.table_kind;
  v_benefit_id uuid;
  v_existing_session_id uuid;
  v_amount integer;
  v_percent_id uuid;
  v_percent_amount integer;
  v_gross integer;
  v_new_percent integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  select ba.id, ba.table_session_id, ba.amount into v_benefit_id, v_existing_session_id, v_amount
  from public.benefit_applications ba where ba.idempotency_key = p_idempotency_key;
  if v_benefit_id is not null then
    if v_existing_session_id <> p_table_session_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another benefit';
    end if;
    return query select v_benefit_id, v_amount, false; return;
  end if;

  select ts.status, pt.kind into v_status, v_kind
  from public.table_sessions ts join public.physical_tables pt on pt.id = ts.physical_table_id
  where ts.id = p_table_session_id for update of ts;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_kind <> 'GENERAL' then
    raise exception using errcode = '55000', message = 'jackpot is for general tables only';
  end if;
  if v_status <> 'CHECKOUT_PENDING' then
    raise exception using errcode = '55000', message = 'benefit requires checkout pending';
  end if;
  if private.active_jackpot_amount(p_table_session_id) > 0 then
    raise exception using errcode = '23505', message = 'jackpot already applied';
  end if;

  v_amount := private.jackpot_liquor_amount(p_table_session_id);
  if v_amount <= 0 then
    raise exception using errcode = '55000', message = 'jackpot requires soju or beer';
  end if;

  insert into public.benefit_applications(
    table_session_id, benefit_type, amount, reason, applied_by_staff_id, idempotency_key
  ) values (
    p_table_session_id, 'JACKPOT_777'::text::public.benefit_type, v_amount,
    '잭팟 777 · 소주·병맥주 전액 할인', p_staff_id, p_idempotency_key
  ) returning id into v_benefit_id;

  -- A 10% member discount applied earlier is recalculated on what is left.
  select ba.id, ba.amount into v_percent_id, v_percent_amount
  from public.benefit_applications ba
  where ba.table_session_id = p_table_session_id and ba.revoked_at is null
    and ba.benefit_type = 'MEMBER_PERCENT';
  if v_percent_id is not null then
    select coalesce(sum(oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)), 0)::integer into v_gross
    from public.orders o join public.order_items oi on oi.order_id = o.id
    where o.table_session_id = p_table_session_id and o.status = 'CONFIRMED' and oi.item_type = 'PAID';
    v_new_percent := ((v_gross - v_amount) * 10) / 100;
    if v_new_percent <> v_percent_amount then
      update public.benefit_applications
      set revoked_at = now(), revoked_by_staff_id = p_staff_id, revocation_reason = '잭팟 777 적용으로 10% 할인 재계산'
      where id = v_percent_id;
      insert into public.benefit_applications(
        table_session_id, benefit_type, amount, reason, applied_by_staff_id, idempotency_key
      ) values (
        p_table_session_id, 'MEMBER_PERCENT', v_new_percent,
        '회원 유료 주문금액 10% 할인(잭팟 제외 금액 기준, 원 미만 버림, 동아리 전액 부담)',
        p_staff_id, 'jackpot-recalc-' || v_benefit_id::text
      );
    end if;
  end if;

  update public.table_sessions set version = version + 1 where id = p_table_session_id;
  return query select v_benefit_id, v_amount, true;
end;
$$;

-- Same as before, except the 10% base excludes an applied jackpot.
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
  v_gross := v_gross - private.active_jackpot_amount(p_table_session_id);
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

-- Same as before, plus the jackpot discount in the collected amount and payment record.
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
  v_member_percent integer; v_jackpot integer;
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
    coalesce(sum(ba.amount) filter (where ba.benefit_type = 'MEMBER_PERCENT'), 0)::integer,
    coalesce(sum(ba.amount) filter (where ba.benefit_type::text = 'JACKPOT_777'), 0)::integer
  into v_member, v_manual, v_member_percent, v_jackpot
  from public.benefit_applications ba
  where ba.table_session_id = p_table_session_id and ba.revoked_at is null;
  v_collected := v_gross - v_member - v_manual - v_jackpot;
  if v_collected < 0 then raise exception using errcode = '22023', message = 'discount exceeds gross amount'; end if;
  v_owner := (v_gross * 50) / 100;
  select coalesce(sum(ct.delta), 0)::integer into v_coin_balance
  from public.coin_transactions ct where ct.table_session_id = p_table_session_id;
  insert into public.payments(
    table_session_id, status, gross_amount, member_discount_amount, manual_discount_amount,
    jackpot_discount_amount,
    collected_amount, settlement_base_amount, owner_share_amount, settlement_policy_snapshot,
    idempotency_key, completed_by_staff_id, payment_method, transfer_confirmed,
    table_session_version_snapshot, settlement_status
  ) values (
    p_table_session_id, 'COMPLETED', v_gross, v_member, v_manual, v_jackpot, v_collected, v_gross, v_owner,
    jsonb_build_object(
      'customer_payment_status', 'COMPLETED',
      'settlement_status', 'PROVISIONAL',
      'general_owner_share_percent', 50,
      'general_owner_share_basis', 'GROSS_BEFORE_DISCOUNT',
      'paid_sales_owner_share_amount', v_owner,
      'member_percent_discount_amount', v_member_percent,
      'member_discount_responsibility', case when v_member_percent > 0 then 'CLUB_FULL' else 'NOT_APPLICABLE' end,
      'jackpot_777_discount_amount', v_jackpot,
      'jackpot_settlement', case when v_jackpot > 0 then 'UNCONFIRMED' else 'NOT_APPLICABLE' end,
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

-- Cancel menu lines while the table is waiting for checkout, in one transaction:
-- applied discounts are released (amounts would be stale), the lines are
-- cancelled through the normal cancel_order_items path (coins reclaimed,
-- history kept), and the table goes back to checkout if anything is still owed.
create or replace function public.cancel_items_in_checkout(
  p_table_session_id uuid, p_staff_id uuid, p_items jsonb,
  p_reason_code text, p_reason_detail text, p_idempotency_key text
)
returns table(cancellation_batch_id uuid, revoked_benefits integer, session_status text, was_created boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status;
  v_kind public.table_kind;
  v_batch uuid;
  v_created boolean;
  v_revoked integer := 0;
begin
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ts.status, pt.kind into v_status, v_kind
  from public.table_sessions ts join public.physical_tables pt on pt.id = ts.physical_table_id
  where ts.id = p_table_session_id for update of ts;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;

  -- Replay of a finished request: report it without doing anything again.
  select b.id into v_batch from public.order_item_cancellation_batches b
  where b.idempotency_key = p_idempotency_key and b.table_session_id = p_table_session_id;
  if v_batch is not null then
    return query select v_batch, 0, v_status::text, false; return;
  end if;

  if v_kind <> 'GENERAL' then
    raise exception using errcode = '55000', message = 'checkout cancellation is for general tables only';
  end if;
  if v_status <> 'CHECKOUT_PENDING' then
    raise exception using errcode = '55000', message = 'table session is not waiting for checkout';
  end if;
  if exists (select 1 from public.payments p where p.table_session_id = p_table_session_id and p.status = 'COMPLETED') then
    raise exception using errcode = '55000', message = 'completed payment cannot be reopened';
  end if;

  update public.benefit_applications ba
  set revoked_at = now(), revoked_by_staff_id = p_staff_id, revocation_reason = '결제 화면 메뉴 취소로 할인 해제'
  where ba.table_session_id = p_table_session_id and ba.revoked_at is null;
  get diagnostics v_revoked = row_count;

  update public.table_sessions set status = 'OPEN', version = version + 1 where id = p_table_session_id;

  select c.cancellation_batch_id, c.was_created into v_batch, v_created
  from public.cancel_order_items(p_table_session_id, p_staff_id, p_items, p_reason_code, p_reason_detail, p_idempotency_key) c;

  if exists (
    select 1 from public.orders o join public.order_items oi on oi.order_id = o.id
    where o.table_session_id = p_table_session_id and o.status = 'CONFIRMED'
      and oi.item_type = 'PAID' and oi.quantity > oi.cancelled_quantity
  ) then
    update public.table_sessions set status = 'CHECKOUT_PENDING', version = version + 1 where id = p_table_session_id;
    v_status := 'CHECKOUT_PENDING';
  else
    v_status := 'OPEN';
  end if;

  return query select v_batch, v_revoked, v_status::text, v_created;
end;
$$;

revoke all on function public.apply_jackpot_777(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.cancel_items_in_checkout(uuid, uuid, jsonb, text, text, text) from public, anon, authenticated;
grant execute on function public.apply_jackpot_777(uuid, uuid, text) to service_role;
grant execute on function public.cancel_items_in_checkout(uuid, uuid, jsonb, text, text, text) to service_role;
