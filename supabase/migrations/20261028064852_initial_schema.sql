create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated, service_role;

create type public.setting_status as enum ('CONFIRMED', 'UNCONFIRMED');
create type public.table_kind as enum ('GENERAL', 'MEETING');
create type public.table_session_status as enum ('OPEN', 'CHECKOUT_PENDING', 'CLOSED', 'CANCELLED');
create type public.menu_category as enum ('SET', 'FOOD', 'ALCOHOL', 'DRINK');
create type public.meeting_reservation_status as enum (
  'CONFIRMED',
  'MENU_CONFIRMED',
  'KITCHEN_NOTIFIED',
  'SETUP_COMPLETE',
  'SEATED',
  'CLOSED',
  'CANCELLED'
);
create type public.meeting_menu_role as enum ('SOUP', 'MAIN', 'SIDE');
create type public.order_status as enum ('CONFIRMED', 'CANCELLED');
create type public.order_item_type as enum ('PAID', 'COIN_REWARD', 'MEETING_INCLUDED');
create type public.benefit_type as enum ('MEMBER_PERCENT', 'MEMBER_DRINK_SERVICE', 'MANUAL_AMOUNT');
create type public.coin_transaction_type as enum ('EARN', 'REDEEM', 'ADJUST', 'CORRECTION');
create type public.payment_status as enum ('COMPLETED', 'VOIDED');

create table public.staff (
  id uuid primary key default gen_random_uuid(),
  display_name text not null check (length(btrim(display_name)) between 1 and 50),
  code_lookup text not null unique check (code_lookup ~ '^[0-9a-f]{64}$'),
  code_hash text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.admin_profiles (
  auth_user_id uuid primary key references auth.users(id) on delete cascade,
  email text not null unique check (email = lower(email)),
  is_active boolean not null default true,
  mfa_required boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.staff_sessions (
  id uuid primary key default gen_random_uuid(),
  auth_user_id uuid not null unique references auth.users(id) on delete cascade,
  staff_id uuid not null references public.staff(id) on delete restrict,
  expires_at timestamptz not null,
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  check (expires_at > created_at)
);

create index staff_sessions_staff_id_idx on public.staff_sessions(staff_id);
create index staff_sessions_active_lookup_idx on public.staff_sessions(auth_user_id, expires_at)
where revoked_at is null;

create table public.login_attempts (
  id bigint generated always as identity primary key,
  subject_hash text not null check (subject_hash ~ '^[0-9a-f]{64}$'),
  source_hash text not null check (source_hash ~ '^[0-9a-f]{64}$'),
  failed_at timestamptz not null default now()
);

create index login_attempts_bucket_idx
on public.login_attempts(subject_hash, source_hash, failed_at desc);

create table public.app_settings (
  key text primary key,
  value jsonb not null,
  status public.setting_status not null default 'UNCONFIRMED',
  updated_by_auth_user_id uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table public.physical_tables (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z][0-9]{2}$'),
  label text not null,
  zone text not null,
  kind public.table_kind not null,
  capacity smallint not null check (capacity > 0),
  is_active boolean not null default true,
  x numeric(5,2) not null check (x between 0 and 100),
  y numeric(5,2) not null check (y between 0 and 100),
  width numeric(5,2) not null check (width > 0 and width <= 100),
  height numeric(5,2) not null check (height > 0 and height <= 100),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.menu_items (
  id uuid primary key default gen_random_uuid(),
  sku text not null unique,
  name text not null unique,
  category public.menu_category not null,
  price integer not null check (price >= 0),
  coin_earn_per_unit smallint not null default 0 check (coin_earn_per_unit >= 0),
  coin_redeem_cost smallint check (coin_redeem_cost > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.menu_set_components (
  set_menu_item_id uuid not null references public.menu_items(id) on delete cascade,
  component_menu_item_id uuid not null references public.menu_items(id) on delete restrict,
  quantity smallint not null default 1 check (quantity > 0),
  primary key (set_menu_item_id, component_menu_item_id),
  check (set_menu_item_id <> component_menu_item_id)
);

create table public.meeting_reservations (
  id uuid primary key default gen_random_uuid(),
  physical_table_id uuid not null references public.physical_tables(id) on delete restrict,
  starts_at timestamptz not null,
  guest_display_name text not null check (length(btrim(guest_display_name)) between 1 and 100),
  party_size smallint not null check (party_size > 0),
  deposit_amount integer not null default 0 check (deposit_amount >= 0),
  deposit_confirmed boolean not null default false,
  status public.meeting_reservation_status not null default 'CONFIRMED',
  created_by_staff_id uuid references public.staff(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (physical_table_id, starts_at)
);

create index meeting_reservations_starts_at_idx on public.meeting_reservations(starts_at);

create table public.meeting_reservation_items (
  id uuid primary key default gen_random_uuid(),
  meeting_reservation_id uuid not null references public.meeting_reservations(id) on delete cascade,
  menu_item_id uuid not null references public.menu_items(id) on delete restrict,
  menu_role public.meeting_menu_role not null,
  quantity smallint not null default 1 check (quantity > 0),
  unit_price_snapshot integer not null check (unit_price_snapshot >= 0),
  created_at timestamptz not null default now(),
  unique (meeting_reservation_id, menu_role)
);

create table public.table_sessions (
  id uuid primary key default gen_random_uuid(),
  physical_table_id uuid not null references public.physical_tables(id) on delete restrict,
  meeting_reservation_id uuid unique references public.meeting_reservations(id) on delete restrict,
  status public.table_session_status not null default 'OPEN',
  version integer not null default 1 check (version > 0),
  opened_by_staff_id uuid not null references public.staff(id) on delete restrict,
  closed_by_staff_id uuid references public.staff(id) on delete restrict,
  opened_at timestamptz not null default now(),
  closed_at timestamptz,
  check ((status in ('CLOSED', 'CANCELLED')) = (closed_at is not null))
);

create unique index table_sessions_one_active_per_table_idx
on public.table_sessions(physical_table_id)
where status in ('OPEN', 'CHECKOUT_PENDING');

create index table_sessions_status_idx on public.table_sessions(status, physical_table_id);

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  table_session_id uuid not null references public.table_sessions(id) on delete restrict,
  status public.order_status not null default 'CONFIRMED',
  notes text check (notes is null or length(notes) <= 500),
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  created_by_staff_id uuid not null references public.staff(id) on delete restrict,
  cancelled_by_staff_id uuid references public.staff(id) on delete restrict,
  cancellation_reason text,
  created_at timestamptz not null default now(),
  cancelled_at timestamptz,
  check ((status = 'CANCELLED') = (cancelled_at is not null))
);

create index orders_table_session_created_idx on public.orders(table_session_id, created_at);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  menu_item_id uuid not null references public.menu_items(id) on delete restrict,
  menu_name_snapshot text not null,
  unit_price_snapshot integer not null check (unit_price_snapshot >= 0),
  quantity smallint not null check (quantity > 0),
  cancelled_quantity smallint not null default 0 check (cancelled_quantity >= 0 and cancelled_quantity <= quantity),
  item_type public.order_item_type not null,
  created_at timestamptz not null default now()
);

create index order_items_order_id_idx on public.order_items(order_id);

create table public.order_item_fulfillments (
  id uuid primary key default gen_random_uuid(),
  order_item_id uuid not null references public.order_items(id) on delete restrict,
  quantity smallint not null check (quantity > 0),
  fulfilled_by_staff_id uuid not null references public.staff(id) on delete restrict,
  fulfilled_at timestamptz not null default now()
);

create index order_item_fulfillments_item_idx
on public.order_item_fulfillments(order_item_id, fulfilled_at);

create table public.benefit_applications (
  id uuid primary key default gen_random_uuid(),
  table_session_id uuid not null references public.table_sessions(id) on delete restrict,
  benefit_type public.benefit_type not null,
  amount integer not null check (amount >= 0),
  reason text,
  applied_by_staff_id uuid not null references public.staff(id) on delete restrict,
  applied_at timestamptz not null default now(),
  revoked_at timestamptz,
  revoked_by_staff_id uuid references public.staff(id) on delete restrict
);

create unique index benefit_applications_one_member_coupon_idx
on public.benefit_applications(table_session_id)
where benefit_type in ('MEMBER_PERCENT', 'MEMBER_DRINK_SERVICE') and revoked_at is null;

create table public.benefit_allocations (
  id uuid primary key default gen_random_uuid(),
  benefit_application_id uuid not null references public.benefit_applications(id) on delete restrict,
  order_item_id uuid not null references public.order_items(id) on delete restrict,
  quantity smallint check (quantity > 0),
  amount integer not null check (amount >= 0),
  created_at timestamptz not null default now(),
  unique (benefit_application_id, order_item_id)
);

create table public.coin_transactions (
  id uuid primary key default gen_random_uuid(),
  table_session_id uuid not null references public.table_sessions(id) on delete restrict,
  order_item_id uuid references public.order_items(id) on delete restrict,
  transaction_type public.coin_transaction_type not null,
  delta smallint not null check (delta <> 0),
  item_quantity smallint check (item_quantity > 0),
  reason text,
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  created_by_staff_id uuid not null references public.staff(id) on delete restrict,
  created_at timestamptz not null default now()
);

create index coin_transactions_session_created_idx
on public.coin_transactions(table_session_id, created_at);

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  table_session_id uuid not null references public.table_sessions(id) on delete restrict,
  status public.payment_status not null default 'COMPLETED',
  gross_amount integer not null check (gross_amount >= 0),
  member_discount_amount integer not null default 0 check (member_discount_amount >= 0),
  manual_discount_amount integer not null default 0 check (manual_discount_amount >= 0),
  collected_amount integer not null check (collected_amount >= 0),
  settlement_base_amount integer not null check (settlement_base_amount >= 0),
  owner_share_amount integer not null check (owner_share_amount >= 0),
  settlement_policy_snapshot jsonb not null,
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 200),
  completed_by_staff_id uuid not null references public.staff(id) on delete restrict,
  completed_at timestamptz not null default now(),
  voided_by_auth_user_id uuid references auth.users(id) on delete restrict,
  voided_at timestamptz,
  void_reason text,
  corrects_payment_id uuid references public.payments(id) on delete restrict,
  check (member_discount_amount + manual_discount_amount <= gross_amount),
  check ((status = 'VOIDED') = (voided_at is not null))
);

create unique index payments_one_completed_per_session_idx
on public.payments(table_session_id)
where status = 'COMPLETED';

create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  description text not null,
  amount integer not null check (amount >= 0),
  incurred_at timestamptz not null,
  created_by_auth_user_id uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now()
);

create table public.audit_logs (
  id bigint generated always as identity primary key,
  actor_auth_user_id uuid references auth.users(id) on delete set null,
  actor_staff_id uuid references public.staff(id) on delete set null,
  action text not null,
  entity_type text not null,
  entity_id text not null,
  before_data jsonb,
  after_data jsonb,
  created_at timestamptz not null default now()
);

create index audit_logs_entity_idx on public.audit_logs(entity_type, entity_id, created_at desc);

create or replace function private.current_staff_id()
returns uuid
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select ss.staff_id
  from public.staff_sessions ss
  join public.staff s on s.id = ss.staff_id
  where ss.auth_user_id = (select auth.uid())
    and ss.revoked_at is null
    and ss.expires_at > now()
    and s.is_active
  limit 1
$$;

create or replace function private.is_active_staff()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public, private
as $$
  select private.current_staff_id() is not null
$$;

create or replace function private.is_admin()
returns boolean
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select exists (
    select 1
    from public.admin_profiles ap
    where ap.auth_user_id = (select auth.uid())
      and ap.is_active
      and (
        not ap.mfa_required
        or coalesce((select auth.jwt() ->> 'aal'), '') = 'aal2'
      )
  )
$$;

revoke all on function private.current_staff_id() from public, anon;
revoke all on function private.is_active_staff() from public, anon;
revoke all on function private.is_admin() from public, anon;
grant execute on function private.current_staff_id() to authenticated, service_role;
grant execute on function private.is_active_staff() to authenticated, service_role;
grant execute on function private.is_admin() to authenticated, service_role;

create or replace function public.staff_login_lock_status(
  p_subject_hash text,
  p_source_hash text
)
returns table(is_locked boolean, failure_count integer, locked_until timestamptz)
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer;
  v_latest timestamptz;
begin
  if p_subject_hash !~ '^[0-9a-f]{64}$' or p_source_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid login bucket';
  end if;

  select count(*)::integer, max(failed_at)
  into v_count, v_latest
  from public.login_attempts
  where subject_hash = p_subject_hash
    and source_hash = p_source_hash
    and failed_at > now() - interval '15 minutes';

  return query
  select
    v_count >= 5 and v_latest + interval '15 minutes' > now(),
    v_count,
    case when v_count >= 5 then v_latest + interval '15 minutes' else null end;
end;
$$;

create or replace function public.record_staff_login_failure(
  p_subject_hash text,
  p_source_hash text
)
returns table(is_locked boolean, failure_count integer, locked_until timestamptz)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if p_subject_hash !~ '^[0-9a-f]{64}$' or p_source_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid login bucket';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_subject_hash || ':' || p_source_hash, 0));

  insert into public.login_attempts(subject_hash, source_hash)
  values (p_subject_hash, p_source_hash);

  delete from public.login_attempts
  where failed_at <= now() - interval '24 hours';

  return query
  select * from public.staff_login_lock_status(p_subject_hash, p_source_hash);
end;
$$;

create or replace function public.clear_staff_login_failures(
  p_subject_hash text,
  p_source_hash text
)
returns void
language sql
security definer
set search_path = pg_catalog, public
as $$
  delete from public.login_attempts
  where subject_hash = p_subject_hash
    and source_hash = p_source_hash
$$;

revoke all on function public.staff_login_lock_status(text, text) from public, anon, authenticated;
revoke all on function public.record_staff_login_failure(text, text) from public, anon, authenticated;
revoke all on function public.clear_staff_login_failures(text, text) from public, anon, authenticated;
grant execute on function public.staff_login_lock_status(text, text) to service_role;
grant execute on function public.record_staff_login_failure(text, text) to service_role;
grant execute on function public.clear_staff_login_failures(text, text) to service_role;

alter table public.staff enable row level security;
alter table public.admin_profiles enable row level security;
alter table public.staff_sessions enable row level security;
alter table public.login_attempts enable row level security;
alter table public.app_settings enable row level security;
alter table public.physical_tables enable row level security;
alter table public.menu_items enable row level security;
alter table public.menu_set_components enable row level security;
alter table public.meeting_reservations enable row level security;
alter table public.meeting_reservation_items enable row level security;
alter table public.table_sessions enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.order_item_fulfillments enable row level security;
alter table public.benefit_applications enable row level security;
alter table public.benefit_allocations enable row level security;
alter table public.coin_transactions enable row level security;
alter table public.payments enable row level security;
alter table public.expenses enable row level security;
alter table public.audit_logs enable row level security;

revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
grant all on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to service_role;

grant select on public.staff to authenticated;
grant select on public.admin_profiles to authenticated;
grant select on public.staff_sessions to authenticated;
grant select on public.app_settings to authenticated;
grant select on public.physical_tables to authenticated;
grant select on public.menu_items to authenticated;
grant select on public.menu_set_components to authenticated;
grant select on public.meeting_reservations to authenticated;
grant select on public.meeting_reservation_items to authenticated;
grant select on public.table_sessions to authenticated;
grant select on public.orders to authenticated;
grant select on public.order_items to authenticated;
grant select on public.order_item_fulfillments to authenticated;
grant select on public.benefit_applications to authenticated;
grant select on public.benefit_allocations to authenticated;
grant select on public.coin_transactions to authenticated;
grant select on public.payments to authenticated;
grant select on public.expenses to authenticated;
grant select on public.audit_logs to authenticated;

create policy "verified staff can read their own profile"
on public.staff for select
to authenticated
using (id = (select private.current_staff_id()) or (select private.is_admin()));

create policy "users can read their own active admin profile"
on public.admin_profiles for select
to authenticated
using (
  (auth_user_id = (select auth.uid()) and is_active)
  or (select private.is_admin())
);

create policy "verified staff can read their own session"
on public.staff_sessions for select
to authenticated
using (
  (auth_user_id = (select auth.uid()) and (select private.is_active_staff()))
  or (select private.is_admin())
);

do $$
declare
  target_table text;
begin
  foreach target_table in array array[
    'app_settings',
    'physical_tables',
    'menu_items',
    'menu_set_components',
    'meeting_reservations',
    'meeting_reservation_items',
    'table_sessions',
    'orders',
    'order_items',
    'order_item_fulfillments',
    'benefit_applications',
    'benefit_allocations',
    'coin_transactions',
    'payments',
    'expenses',
    'audit_logs'
  ]
  loop
    execute format(
      'create policy "verified operators can read" on public.%I for select to authenticated using ((select private.is_active_staff()) or (select private.is_admin()))',
      target_table
    );
  end loop;
end
$$;

alter default privileges for role postgres in schema public revoke all on tables from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated;
alter default privileges for role postgres in schema public revoke execute on functions from public, anon, authenticated;
alter default privileges for role postgres in schema public grant all on tables to service_role;
alter default privileges for role postgres in schema public grant usage, select on sequences to service_role;
