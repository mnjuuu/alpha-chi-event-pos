-- Admin-only "test data reset" for switching from beta to real operation.
--
-- Deletes operational records only: table sessions (rounds) and everything
-- hanging off them (orders, fulfillments, cancellations, payments, benefits,
-- coin ledger) plus meeting reservations. Store settings (menus, prices, set
-- components, tables, staff, app settings, admin accounts, expenses, audit
-- logs) are never touched.
--
-- Safety: admin + MFA check, typed confirmation "초기화", a full JSON backup
-- stored in data_reset_archives inside the same transaction before deleting,
-- an audit log row, and a one-way lock for after the switch to operation.

create table public.data_reset_archives (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  created_by_auth_user_id uuid references auth.users(id) on delete set null,
  row_counts jsonb not null,
  data jsonb not null
);

alter table public.data_reset_archives enable row level security;
revoke all on public.data_reset_archives from public, anon, authenticated;
grant all on public.data_reset_archives to service_role;
-- No RLS policies: only the admin functions below (security definer) read it.

insert into public.app_settings(key, value, status)
values ('test_data_reset', '{"locked": false}', 'CONFIRMED')
on conflict (key) do nothing;

-- Tables in delete order (children first). The snapshot uses the same list.
create or replace function private.test_data_tables()
returns text[] language sql immutable set search_path = '' as $$
  select array[
    'coin_transactions', 'benefit_coin_reclaims', 'benefit_allocations', 'benefit_applications',
    'payments', 'order_item_cancellations', 'order_item_cancellation_batches',
    'order_item_fulfillments', 'order_items', 'orders', 'table_sessions',
    'meeting_reservation_events', 'meeting_reservation_items', 'meeting_reservations'
  ]::text[]
$$;

create or replace function private.test_data_snapshot()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_table text;
  v_rows jsonb;
  v_result jsonb := '{}'::jsonb;
begin
  foreach v_table in array private.test_data_tables() loop
    execute format('select coalesce(jsonb_agg(to_jsonb(t)), ''[]''::jsonb) from public.%I t', v_table)
    into v_rows;
    v_result := v_result || jsonb_build_object(v_table, v_rows);
  end loop;
  return v_result;
end;
$$;

create or replace function private.test_data_counts(p_snapshot jsonb)
returns jsonb language sql immutable set search_path = '' as $$
  select coalesce(jsonb_object_agg(t, jsonb_array_length(coalesce(p_snapshot -> t, '[]'::jsonb))), '{}'::jsonb)
  from unnest(private.test_data_tables()) as t
$$;

create or replace function private.test_data_reset_locked()
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select (s.value ->> 'locked')::boolean from public.app_settings s where s.key = 'test_data_reset'), true)
$$;

revoke all on function private.test_data_tables() from public, anon, authenticated;
revoke all on function private.test_data_snapshot() from public, anon, authenticated;
revoke all on function private.test_data_counts(jsonb) from public, anon, authenticated;
revoke all on function private.test_data_reset_locked() from public, anon, authenticated;

-- Status for the admin page: lock state, what would be deleted, past backups.
create or replace function private.admin_test_data_reset_status()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_admin() then
    raise exception using errcode = '42501', message = 'active administrator access is required';
  end if;
  return jsonb_build_object(
    'locked', private.test_data_reset_locked(),
    'counts', private.test_data_counts(private.test_data_snapshot()),
    'archives', coalesce((
      select jsonb_agg(jsonb_build_object('id', a.id, 'createdAt', a.created_at, 'rowCounts', a.row_counts)
        order by a.created_at desc)
      from public.data_reset_archives a
    ), '[]'::jsonb)
  );
end;
$$;

-- Backup download without deleting anything.
create or replace function private.admin_export_test_data()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_snapshot jsonb;
begin
  if not private.is_admin() then
    raise exception using errcode = '42501', message = 'active administrator access is required';
  end if;
  v_snapshot := private.test_data_snapshot();
  return jsonb_build_object('exportedAt', now(), 'kind', 'PREVIEW_EXPORT',
    'rowCounts', private.test_data_counts(v_snapshot), 'data', v_snapshot);
end;
$$;

create or replace function private.admin_test_data_archive(p_archive_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_result jsonb;
begin
  if not private.is_admin() then
    raise exception using errcode = '42501', message = 'active administrator access is required';
  end if;
  select jsonb_build_object('archiveId', a.id, 'exportedAt', a.created_at, 'kind', 'RESET_BACKUP',
      'rowCounts', a.row_counts, 'data', a.data)
  into v_result from public.data_reset_archives a where a.id = p_archive_id;
  if v_result is null then raise exception using errcode = 'P0002', message = 'archive not found'; end if;
  return v_result;
end;
$$;

create or replace function private.admin_reset_test_data(p_confirm_text text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_snapshot jsonb;
  v_counts jsonb;
  v_archive_id uuid;
  v_table text;
begin
  if not private.is_admin() then
    raise exception using errcode = '42501', message = 'active administrator access is required';
  end if;
  if p_confirm_text is distinct from '초기화' then
    raise exception using errcode = '22023', message = 'confirmation text must be 초기화';
  end if;

  -- One reset at a time, and block concurrent writes so the backup matches what is deleted.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('admin-test-data-reset', 0));
  lock table public.app_settings in row exclusive mode;
  if private.test_data_reset_locked() then
    raise exception using errcode = '55000', message = 'test data reset is locked';
  end if;
  lock table public.table_sessions, public.orders, public.order_items, public.order_item_fulfillments,
    public.order_item_cancellation_batches, public.order_item_cancellations, public.payments,
    public.benefit_applications, public.benefit_allocations, public.benefit_coin_reclaims,
    public.coin_transactions, public.meeting_reservations, public.meeting_reservation_items,
    public.meeting_reservation_events
    in share row exclusive mode;

  v_snapshot := private.test_data_snapshot();
  v_counts := private.test_data_counts(v_snapshot);
  if not exists (select 1 from jsonb_each_text(v_counts) c where c.value::integer > 0) then
    raise exception using errcode = '55000', message = 'there is no test data to reset';
  end if;

  insert into public.data_reset_archives(created_by_auth_user_id, row_counts, data)
  values (auth.uid(), v_counts, v_snapshot)
  returning id into v_archive_id;

  foreach v_table in array private.test_data_tables() loop
    execute format('delete from public.%I where true', v_table);
  end loop;

  insert into public.audit_logs(actor_auth_user_id, action, entity_type, entity_id, before_data, after_data)
  values (auth.uid(), 'TEST_DATA_RESET', 'data_reset_archive', v_archive_id::text,
    jsonb_build_object('rowCounts', v_counts), jsonb_build_object('archiveId', v_archive_id));

  return jsonb_build_object('archiveId', v_archive_id, 'exportedAt', now(), 'kind', 'RESET_BACKUP',
    'rowCounts', v_counts, 'data', v_snapshot);
end;
$$;

-- One-way switch for real operation. Unlocking needs a deliberate SQL change.
create or replace function private.admin_lock_test_data_reset(p_confirm_text text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not private.is_admin() then
    raise exception using errcode = '42501', message = 'active administrator access is required';
  end if;
  if p_confirm_text is distinct from '운영 전환' then
    raise exception using errcode = '22023', message = 'confirmation text must be 운영 전환';
  end if;
  update public.app_settings
  set value = '{"locked": true}'::jsonb, status = 'CONFIRMED', updated_by_auth_user_id = auth.uid(), updated_at = now()
  where key = 'test_data_reset';
  if not found then
    insert into public.app_settings(key, value, status, updated_by_auth_user_id)
    values ('test_data_reset', '{"locked": true}', 'CONFIRMED', auth.uid());
  end if;
  insert into public.audit_logs(actor_auth_user_id, action, entity_type, entity_id, after_data)
  values (auth.uid(), 'TEST_DATA_RESET_LOCKED', 'app_setting', 'test_data_reset', '{"locked": true}');
  return true;
end;
$$;

revoke all on function private.admin_test_data_reset_status() from public, anon;
revoke all on function private.admin_export_test_data() from public, anon;
revoke all on function private.admin_test_data_archive(uuid) from public, anon;
revoke all on function private.admin_reset_test_data(text) from public, anon;
revoke all on function private.admin_lock_test_data_reset(text) from public, anon;
grant execute on function private.admin_test_data_reset_status() to authenticated;
grant execute on function private.admin_export_test_data() to authenticated;
grant execute on function private.admin_test_data_archive(uuid) to authenticated;
grant execute on function private.admin_reset_test_data(text) to authenticated;
grant execute on function private.admin_lock_test_data_reset(text) to authenticated;

create function public.admin_test_data_reset_status() returns jsonb
language sql security invoker set search_path = '' as $$ select private.admin_test_data_reset_status() $$;
create function public.admin_export_test_data() returns jsonb
language sql security invoker set search_path = '' as $$ select private.admin_export_test_data() $$;
create function public.admin_test_data_archive(p_archive_id uuid) returns jsonb
language sql security invoker set search_path = '' as $$ select private.admin_test_data_archive(p_archive_id) $$;
create function public.admin_reset_test_data(p_confirm_text text) returns jsonb
language sql security invoker set search_path = '' as $$ select private.admin_reset_test_data(p_confirm_text) $$;
create function public.admin_lock_test_data_reset(p_confirm_text text) returns boolean
language sql security invoker set search_path = '' as $$ select private.admin_lock_test_data_reset(p_confirm_text) $$;

revoke all on function public.admin_test_data_reset_status() from public, anon;
revoke all on function public.admin_export_test_data() from public, anon;
revoke all on function public.admin_test_data_archive(uuid) from public, anon;
revoke all on function public.admin_reset_test_data(text) from public, anon;
revoke all on function public.admin_lock_test_data_reset(text) from public, anon;
grant execute on function public.admin_test_data_reset_status() to authenticated;
grant execute on function public.admin_export_test_data() to authenticated;
grant execute on function public.admin_test_data_archive(uuid) to authenticated;
grant execute on function public.admin_reset_test_data(text) to authenticated;
grant execute on function public.admin_lock_test_data_reset(text) to authenticated;
