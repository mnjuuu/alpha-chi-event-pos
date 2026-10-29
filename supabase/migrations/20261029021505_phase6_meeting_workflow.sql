-- Phase 6: meeting reservations, included menus, preparation, seating,
-- additional-order checkout, and reservation turnover.

alter table public.meeting_reservations
add column idempotency_key text check (idempotency_key is null or length(idempotency_key) between 8 and 200),
add column updated_by_staff_id uuid references public.staff(id) on delete restrict,
add column deposit_confirmed_at timestamptz,
add column menu_confirmed_at timestamptz,
add column kitchen_notified_at timestamptz,
add column setup_completed_at timestamptz,
add column seated_at timestamptz,
add column closed_at timestamptz,
add constraint meeting_reservations_deposit_confirmation_check check (
  deposit_confirmed = (deposit_confirmed_at is not null)
),
add constraint meeting_reservations_closed_at_check check (
  (status = 'CLOSED') = (closed_at is not null)
);

create unique index meeting_reservations_idempotency_idx
on public.meeting_reservations(idempotency_key)
where idempotency_key is not null;

create index meeting_reservations_table_status_start_idx
on public.meeting_reservations(physical_table_id, status, starts_at);

create index meeting_reservation_items_menu_item_idx
on public.meeting_reservation_items(menu_item_id);

create table public.meeting_reservation_events (
  id uuid primary key default gen_random_uuid(),
  meeting_reservation_id uuid not null references public.meeting_reservations(id) on delete restrict,
  event_type text not null check (event_type in (
    'CREATED', 'DEPOSIT_UPDATED', 'STATUS_CHANGED', 'SEATED', 'CLOSED'
  )),
  from_status public.meeting_reservation_status,
  to_status public.meeting_reservation_status,
  details jsonb not null default '{}'::jsonb,
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  created_by_staff_id uuid not null references public.staff(id) on delete restrict,
  created_at timestamptz not null default now()
);

create index meeting_reservation_events_reservation_created_idx
on public.meeting_reservation_events(meeting_reservation_id, created_at);

alter table public.meeting_reservation_events enable row level security;
revoke all on table public.meeting_reservation_events from public, anon, authenticated;
grant select on table public.meeting_reservation_events to authenticated;
grant all on table public.meeting_reservation_events to service_role;

create policy "verified operators can read"
on public.meeting_reservation_events for select to authenticated
using ((select private.is_active_staff()) or (select private.is_admin()));

create or replace function public.create_meeting_reservation(
  p_physical_table_id uuid,
  p_starts_at timestamptz,
  p_guest_display_name text,
  p_party_size smallint,
  p_deposit_amount integer,
  p_deposit_confirmed boolean,
  p_items jsonb,
  p_staff_id uuid,
  p_idempotency_key text
)
returns table(meeting_reservation_id uuid, was_created boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_reservation_id uuid;
  v_existing_table_id uuid;
  v_kind public.table_kind;
  v_active boolean;
  v_item_count integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if p_guest_display_name is null or length(btrim(p_guest_display_name)) not between 1 and 100 then
    raise exception using errcode = '22023', message = 'invalid guest display name';
  end if;
  if p_party_size is null or p_party_size < 1 or p_party_size > 8 then
    raise exception using errcode = '22023', message = 'meeting party size must be between 1 and 8';
  end if;
  if p_deposit_amount is null or p_deposit_amount < 0 then
    raise exception using errcode = '22023', message = 'invalid deposit amount';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  if (p_starts_at at time zone 'Asia/Seoul')::date <> date '2026-10-30'
    or (p_starts_at at time zone 'Asia/Seoul')::time not in (time '19:00', time '21:00', time '23:00') then
    raise exception using errcode = '22023', message = 'meeting start must use an event time slot';
  end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) <> 3 then
    raise exception using errcode = '22023', message = 'meeting menu requires soup, main, and side';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_items) item
    where jsonb_typeof(item) <> 'object'
      or coalesce(item ->> 'menu_item_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
      or coalesce(item ->> 'menu_role', '') not in ('SOUP', 'MAIN', 'SIDE')
  ) then
    raise exception using errcode = '22023', message = 'invalid meeting menu item';
  end if;
  if (select count(distinct item ->> 'menu_role') from jsonb_array_elements(p_items) item) <> 3 then
    raise exception using errcode = '22023', message = 'meeting menu roles must be unique';
  end if;

  select mr.id, mr.physical_table_id into v_reservation_id, v_existing_table_id
  from public.meeting_reservations mr
  where mr.idempotency_key = p_idempotency_key;
  if v_reservation_id is not null then
    if v_existing_table_id <> p_physical_table_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another meeting reservation';
    end if;
    return query select v_reservation_id, false;
    return;
  end if;

  select pt.kind, pt.is_active into v_kind, v_active
  from public.physical_tables pt
  where pt.id = p_physical_table_id
  for update;
  if not found then raise exception using errcode = 'P0002', message = 'physical table not found'; end if;
  if v_kind <> 'MEETING' or not v_active then
    raise exception using errcode = '55000', message = 'active meeting table is required';
  end if;

  select count(*)::integer into v_item_count
  from jsonb_array_elements(p_items) item
  join public.menu_items mi on mi.id = (item ->> 'menu_item_id')::uuid
  where mi.is_active and mi.category = 'FOOD';
  if v_item_count <> 3 then
    raise exception using errcode = '22023', message = 'meeting included menus must be active food items';
  end if;

  insert into public.meeting_reservations(
    physical_table_id, starts_at, guest_display_name, party_size,
    deposit_amount, deposit_confirmed, deposit_confirmed_at, status,
    created_by_staff_id, updated_by_staff_id, idempotency_key, menu_confirmed_at
  ) values (
    p_physical_table_id, p_starts_at, btrim(p_guest_display_name), p_party_size,
    p_deposit_amount, p_deposit_confirmed,
    case when p_deposit_confirmed then now() else null end,
    'MENU_CONFIRMED', p_staff_id, p_staff_id, p_idempotency_key, now()
  ) returning id into v_reservation_id;

  insert into public.meeting_reservation_items(
    meeting_reservation_id, menu_item_id, menu_role, quantity, unit_price_snapshot
  )
  select v_reservation_id, mi.id, (item ->> 'menu_role')::public.meeting_menu_role,
    1, mi.price
  from jsonb_array_elements(p_items) item
  join public.menu_items mi on mi.id = (item ->> 'menu_item_id')::uuid;

  insert into public.meeting_reservation_events(
    meeting_reservation_id, event_type, to_status, details,
    idempotency_key, created_by_staff_id
  ) values (
    v_reservation_id, 'CREATED', 'MENU_CONFIRMED',
    jsonb_build_object('deposit_amount', p_deposit_amount, 'deposit_confirmed', p_deposit_confirmed),
    'meeting-created-' || md5(p_idempotency_key), p_staff_id
  );

  return query select v_reservation_id, true;
exception when unique_violation then
  select mr.id, mr.physical_table_id into v_reservation_id, v_existing_table_id
  from public.meeting_reservations mr where mr.idempotency_key = p_idempotency_key;
  if v_reservation_id is null or v_existing_table_id <> p_physical_table_id then
    raise exception using errcode = '23505', message = 'meeting time slot is already reserved';
  end if;
  return query select v_reservation_id, false;
end;
$$;

create or replace function public.update_meeting_deposit(
  p_meeting_reservation_id uuid,
  p_deposit_amount integer,
  p_deposit_confirmed boolean,
  p_staff_id uuid,
  p_idempotency_key text
)
returns table(meeting_reservation_id uuid, deposit_amount integer, deposit_confirmed boolean, was_updated boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.meeting_reservation_status;
  v_existing_event_id uuid;
  v_existing_reservation_id uuid;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200
    or p_deposit_amount is null or p_deposit_amount < 0 then
    raise exception using errcode = '22023', message = 'invalid meeting deposit request';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select e.id, e.meeting_reservation_id into v_existing_event_id, v_existing_reservation_id from public.meeting_reservation_events e
  where e.idempotency_key = p_idempotency_key;
  if v_existing_event_id is not null then
    if v_existing_reservation_id <> p_meeting_reservation_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another meeting reservation';
    end if;
    return query select p_meeting_reservation_id, mr.deposit_amount, mr.deposit_confirmed, false
    from public.meeting_reservations mr where mr.id = p_meeting_reservation_id;
    return;
  end if;
  select mr.status into v_status from public.meeting_reservations mr
  where mr.id = p_meeting_reservation_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'meeting reservation not found'; end if;
  if v_status in ('CLOSED', 'CANCELLED') then
    raise exception using errcode = '55000', message = 'closed meeting reservation cannot change deposit';
  end if;
  update public.meeting_reservations
  set deposit_amount = p_deposit_amount,
    deposit_confirmed = p_deposit_confirmed,
    deposit_confirmed_at = case when p_deposit_confirmed then coalesce(deposit_confirmed_at, now()) else null end,
    updated_by_staff_id = p_staff_id,
    updated_at = now()
  where id = p_meeting_reservation_id;
  insert into public.meeting_reservation_events(
    meeting_reservation_id, event_type, from_status, to_status, details,
    idempotency_key, created_by_staff_id
  ) values (
    p_meeting_reservation_id, 'DEPOSIT_UPDATED', v_status, v_status,
    jsonb_build_object('deposit_amount', p_deposit_amount, 'deposit_confirmed', p_deposit_confirmed),
    p_idempotency_key, p_staff_id
  );
  return query select p_meeting_reservation_id, p_deposit_amount, p_deposit_confirmed, true;
end;
$$;

create or replace function public.advance_meeting_reservation(
  p_meeting_reservation_id uuid,
  p_target_status public.meeting_reservation_status,
  p_staff_id uuid,
  p_idempotency_key text
)
returns table(meeting_reservation_id uuid, status public.meeting_reservation_status, was_updated boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.meeting_reservation_status;
  v_existing_event_id uuid;
  v_existing_reservation_id uuid;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if p_target_status not in ('KITCHEN_NOTIFIED', 'SETUP_COMPLETE') then
    raise exception using errcode = '22023', message = 'invalid meeting preparation status';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select e.id, e.to_status, e.meeting_reservation_id into v_existing_event_id, v_status, v_existing_reservation_id
  from public.meeting_reservation_events e where e.idempotency_key = p_idempotency_key;
  if v_existing_event_id is not null then
    if v_existing_reservation_id <> p_meeting_reservation_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another meeting reservation';
    end if;
    return query select p_meeting_reservation_id, v_status, false;
    return;
  end if;
  select mr.status into v_status from public.meeting_reservations mr
  where mr.id = p_meeting_reservation_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'meeting reservation not found'; end if;
  if not (
    (v_status = 'MENU_CONFIRMED' and p_target_status = 'KITCHEN_NOTIFIED')
    or (v_status = 'KITCHEN_NOTIFIED' and p_target_status = 'SETUP_COMPLETE')
  ) then raise exception using errcode = '55000', message = 'meeting status transition is not allowed'; end if;
  update public.meeting_reservations
  set status = p_target_status,
    kitchen_notified_at = case when p_target_status = 'KITCHEN_NOTIFIED' then now() else kitchen_notified_at end,
    setup_completed_at = case when p_target_status = 'SETUP_COMPLETE' then now() else setup_completed_at end,
    updated_by_staff_id = p_staff_id,
    updated_at = now()
  where id = p_meeting_reservation_id;
  insert into public.meeting_reservation_events(
    meeting_reservation_id, event_type, from_status, to_status,
    idempotency_key, created_by_staff_id
  ) values (
    p_meeting_reservation_id, 'STATUS_CHANGED', v_status, p_target_status,
    p_idempotency_key, p_staff_id
  );
  return query select p_meeting_reservation_id, p_target_status, true;
end;
$$;

create or replace function public.seat_meeting_reservation(
  p_meeting_reservation_id uuid,
  p_staff_id uuid,
  p_idempotency_key text
)
returns table(table_session_id uuid, was_created boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_table_id uuid;
  v_status public.meeting_reservation_status;
  v_session_id uuid;
  v_order_id uuid;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ts.id into v_session_id
  from public.table_sessions ts where ts.meeting_reservation_id = p_meeting_reservation_id;
  if v_session_id is not null then
    return query select v_session_id, false;
    return;
  end if;
  select mr.physical_table_id into v_table_id from public.meeting_reservations mr
  where mr.id = p_meeting_reservation_id;
  if not found then raise exception using errcode = 'P0002', message = 'meeting reservation not found'; end if;
  perform 1 from public.physical_tables pt where pt.id = v_table_id for update;
  select mr.status into v_status from public.meeting_reservations mr
  where mr.id = p_meeting_reservation_id for update;
  if v_status <> 'SETUP_COMPLETE' then
    raise exception using errcode = '55000', message = 'meeting setup must be complete before seating';
  end if;
  if exists (
    select 1 from public.meeting_reservations previous
    join public.meeting_reservations current on current.id = p_meeting_reservation_id
    where previous.physical_table_id = current.physical_table_id
      and previous.starts_at < current.starts_at
      and previous.status not in ('CLOSED', 'CANCELLED')
  ) then raise exception using errcode = '55000', message = 'previous meeting reservation is not closed'; end if;
  if exists (
    select 1 from public.table_sessions ts
    where ts.physical_table_id = v_table_id and ts.status in ('OPEN', 'CHECKOUT_PENDING')
  ) then raise exception using errcode = '55000', message = 'meeting table already has an active session'; end if;
  insert into public.table_sessions(
    physical_table_id, meeting_reservation_id, status, opened_by_staff_id
  ) values (v_table_id, p_meeting_reservation_id, 'OPEN', p_staff_id)
  returning id into v_session_id;
  insert into public.orders(table_session_id, notes, idempotency_key, created_by_staff_id)
  values (
    v_session_id, '미팅 입장료 포함 기본 메뉴',
    'meeting-included-' || md5(p_idempotency_key), p_staff_id
  ) returning id into v_order_id;
  insert into public.order_items(
    order_id, menu_item_id, menu_name_snapshot, unit_price_snapshot,
    quantity, item_type, coin_earn_per_unit_snapshot
  )
  select v_order_id, mri.menu_item_id, mi.name, mri.unit_price_snapshot,
    mri.quantity, 'MEETING_INCLUDED', 0
  from public.meeting_reservation_items mri
  join public.menu_items mi on mi.id = mri.menu_item_id
  where mri.meeting_reservation_id = p_meeting_reservation_id;
  update public.meeting_reservations
  set status = 'SEATED', seated_at = now(), updated_by_staff_id = p_staff_id, updated_at = now()
  where id = p_meeting_reservation_id;
  insert into public.meeting_reservation_events(
    meeting_reservation_id, event_type, from_status, to_status,
    idempotency_key, created_by_staff_id
  ) values (
    p_meeting_reservation_id, 'SEATED', 'SETUP_COMPLETE', 'SEATED',
    p_idempotency_key, p_staff_id
  );
  return query select v_session_id, true;
exception when unique_violation then
  select ts.id into v_session_id from public.table_sessions ts
  where ts.meeting_reservation_id = p_meeting_reservation_id;
  if v_session_id is null then
    raise exception using errcode = '23505', message = 'meeting table already has an active session';
  end if;
  return query select v_session_id, false;
end;
$$;

create or replace function private.meeting_order_item_guard()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if exists (
    select 1 from public.orders o
    join public.table_sessions ts on ts.id = o.table_session_id
    join public.physical_tables pt on pt.id = ts.physical_table_id
    where o.id = new.order_id and pt.kind = 'MEETING'
  ) then
    if new.item_type = 'COIN_REWARD' then
      raise exception using errcode = '55000', message = 'meeting sessions do not use coin rewards';
    end if;
    new.coin_earn_per_unit_snapshot := 0;
  end if;
  return new;
end;
$$;

create trigger meeting_order_item_guard
before insert on public.order_items
for each row execute function private.meeting_order_item_guard();

create or replace function private.meeting_included_order_cancellation_guard()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if old.status = 'CONFIRMED' and new.status = 'CANCELLED' and exists (
    select 1 from public.order_items oi
    where oi.order_id = old.id and oi.item_type = 'MEETING_INCLUDED'
  ) then
    raise exception using errcode = '55000', message = 'meeting included order cannot be cancelled';
  end if;
  return new;
end;
$$;

create trigger meeting_included_order_cancellation_guard
before update of status on public.orders
for each row execute function private.meeting_included_order_cancellation_guard();

create or replace function public.begin_meeting_checkout(p_table_session_id uuid, p_staff_id uuid)
returns table(table_session_id uuid, session_version integer, was_started boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status;
  v_kind public.table_kind;
  v_reservation_status public.meeting_reservation_status;
  v_version integer;
begin
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ts.status, ts.version, pt.kind, mr.status
  into v_status, v_version, v_kind, v_reservation_status
  from public.table_sessions ts
  join public.physical_tables pt on pt.id = ts.physical_table_id
  join public.meeting_reservations mr on mr.id = ts.meeting_reservation_id
  where ts.id = p_table_session_id for update of ts;
  if not found then raise exception using errcode = 'P0002', message = 'meeting table session not found'; end if;
  if v_kind <> 'MEETING' or v_reservation_status <> 'SEATED' then
    raise exception using errcode = '55000', message = 'seated meeting reservation is required';
  end if;
  if v_status = 'CHECKOUT_PENDING' then
    return query select p_table_session_id, v_version, false;
    return;
  end if;
  if v_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'meeting session cannot enter checkout';
  end if;
  update public.table_sessions set status = 'CHECKOUT_PENDING', version = version + 1
  where id = p_table_session_id returning version into v_version;
  return query select p_table_session_id, v_version, true;
end;
$$;

create or replace function public.complete_meeting_checkout(
  p_table_session_id uuid,
  p_expected_version integer,
  p_transfer_confirmed boolean,
  p_staff_id uuid,
  p_idempotency_key text
)
returns table(
  payment_id uuid, gross_amount integer, collected_amount integer,
  settlement_status text, was_completed boolean
)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status;
  v_version integer;
  v_kind public.table_kind;
  v_reservation_id uuid;
  v_payment_id uuid;
  v_existing_session_id uuid;
  v_gross integer;
begin
  if p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode = '22023', message = 'invalid idempotency key';
  end if;
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select p.id, p.table_session_id, p.gross_amount
  into v_payment_id, v_existing_session_id, v_gross
  from public.payments p where p.idempotency_key = p_idempotency_key;
  if v_payment_id is not null then
    if v_existing_session_id <> p_table_session_id then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another payment';
    end if;
    return query select v_payment_id, v_gross, v_gross, 'PROVISIONAL'::text, false;
    return;
  end if;
  select ts.status, ts.version, ts.meeting_reservation_id, pt.kind
  into v_status, v_version, v_reservation_id, v_kind
  from public.table_sessions ts
  join public.physical_tables pt on pt.id = ts.physical_table_id
  where ts.id = p_table_session_id for update of ts;
  if not found then raise exception using errcode = 'P0002', message = 'meeting table session not found'; end if;
  if v_kind <> 'MEETING' or v_reservation_id is null or v_status <> 'CHECKOUT_PENDING' then
    raise exception using errcode = '55000', message = 'meeting session is not waiting for checkout';
  end if;
  if v_version <> p_expected_version then
    raise exception using errcode = '40001', message = 'table session changed during checkout';
  end if;
  perform 1 from public.meeting_reservations mr where mr.id = v_reservation_id for update;
  perform 1 from public.orders o where o.table_session_id = p_table_session_id order by o.id for update;
  perform 1 from public.order_items oi join public.orders o on o.id = oi.order_id
  where o.table_session_id = p_table_session_id order by oi.id for update of oi;
  select coalesce(sum(oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)), 0)::integer
  into v_gross
  from public.orders o join public.order_items oi on oi.order_id = o.id
  where o.table_session_id = p_table_session_id
    and o.status = 'CONFIRMED' and oi.item_type = 'PAID';
  if v_gross > 0 and p_transfer_confirmed is distinct from true then
    raise exception using errcode = '22023', message = 'bank transfer confirmation is required';
  end if;
  insert into public.payments(
    table_session_id, status, gross_amount, member_discount_amount, manual_discount_amount,
    collected_amount, settlement_base_amount, owner_share_amount, settlement_policy_snapshot,
    idempotency_key, completed_by_staff_id, payment_method, transfer_confirmed,
    table_session_version_snapshot, settlement_status
  ) values (
    p_table_session_id, 'COMPLETED', v_gross, 0, 0, v_gross, v_gross, 0,
    jsonb_build_object(
      'customer_payment_status', 'COMPLETED',
      'meeting_deposit_amount', (select mr.deposit_amount from public.meeting_reservations mr where mr.id = v_reservation_id),
      'meeting_deposit_confirmed', (select mr.deposit_confirmed from public.meeting_reservations mr where mr.id = v_reservation_id),
      'meeting_included_menu_reference_amount', (
        select coalesce(sum(mri.unit_price_snapshot * mri.quantity), 0)::integer
        from public.meeting_reservation_items mri where mri.meeting_reservation_id = v_reservation_id
      ),
      'meeting_additional_order_amount', v_gross,
      'meeting_settlement', 'UNCONFIRMED',
      'owner_share_amount_status', 'UNCONFIRMED'
    ),
    p_idempotency_key, p_staff_id, 'BANK_TRANSFER', true,
    v_version, 'PROVISIONAL'
  ) returning id into v_payment_id;
  update public.table_sessions
  set status = 'CLOSED', closed_by_staff_id = p_staff_id,
    closed_at = now(), version = version + 1
  where id = p_table_session_id;
  update public.meeting_reservations
  set status = 'CLOSED', closed_at = now(), updated_by_staff_id = p_staff_id, updated_at = now()
  where id = v_reservation_id;
  insert into public.meeting_reservation_events(
    meeting_reservation_id, event_type, from_status, to_status, details,
    idempotency_key, created_by_staff_id
  ) values (
    v_reservation_id, 'CLOSED', 'SEATED', 'CLOSED',
    jsonb_build_object('additional_order_amount', v_gross, 'payment_id', v_payment_id),
    'meeting-closed-' || md5(p_idempotency_key), p_staff_id
  );
  return query select v_payment_id, v_gross, v_gross, 'PROVISIONAL'::text, true;
exception when unique_violation then
  select p.id, p.table_session_id, p.gross_amount
  into v_payment_id, v_existing_session_id, v_gross
  from public.payments p where p.idempotency_key = p_idempotency_key;
  if v_payment_id is null or v_existing_session_id <> p_table_session_id then
    raise exception using errcode = '23505', message = 'meeting payment already completed';
  end if;
  return query select v_payment_id, v_gross, v_gross, 'PROVISIONAL'::text, false;
end;
$$;

revoke all on function public.create_meeting_reservation(uuid,timestamptz,text,smallint,integer,boolean,jsonb,uuid,text) from public, anon, authenticated;
revoke all on function public.update_meeting_deposit(uuid,integer,boolean,uuid,text) from public, anon, authenticated;
revoke all on function public.advance_meeting_reservation(uuid,public.meeting_reservation_status,uuid,text) from public, anon, authenticated;
revoke all on function public.seat_meeting_reservation(uuid,uuid,text) from public, anon, authenticated;
revoke all on function public.begin_meeting_checkout(uuid,uuid) from public, anon, authenticated;
revoke all on function public.complete_meeting_checkout(uuid,integer,boolean,uuid,text) from public, anon, authenticated;

grant execute on function public.create_meeting_reservation(uuid,timestamptz,text,smallint,integer,boolean,jsonb,uuid,text) to service_role;
grant execute on function public.update_meeting_deposit(uuid,integer,boolean,uuid,text) to service_role;
grant execute on function public.advance_meeting_reservation(uuid,public.meeting_reservation_status,uuid,text) to service_role;
grant execute on function public.seat_meeting_reservation(uuid,uuid,text) to service_role;
grant execute on function public.begin_meeting_checkout(uuid,uuid) to service_role;
grant execute on function public.complete_meeting_checkout(uuid,integer,boolean,uuid,text) to service_role;

comment on table public.meeting_reservation_events is
  'Append-only phase 6 audit trail for reservation creation, deposits, preparation, seating, and closure.';
comment on function public.complete_meeting_checkout(uuid,integer,boolean,uuid,text) is
  'Collects meeting additional orders only; meeting deposit and included-menu settlement remain explicitly provisional.';
