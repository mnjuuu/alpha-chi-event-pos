-- Cancel a seating that was opened by mistake (no orders yet).
-- Additive only: creates one function. The session row is kept and marked
-- CANCELLED (never deleted), and an audit log row records who cancelled it.
-- Round numbers already skip CANCELLED sessions.
create or replace function public.cancel_empty_table_session(p_table_session_id uuid, p_staff_id uuid)
returns table(table_session_id uuid, was_cancelled boolean)
language plpgsql security invoker set search_path = ''
as $$
declare v_status public.table_session_status; v_kind public.table_kind; v_table uuid;
begin
  if not exists (select 1 from public.staff s where s.id = p_staff_id and s.is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;
  select ts.status, pt.kind, ts.physical_table_id into v_status, v_kind, v_table
  from public.table_sessions ts join public.physical_tables pt on pt.id = ts.physical_table_id
  where ts.id = p_table_session_id for update of ts;
  if not found then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_status = 'CANCELLED' then
    return query select p_table_session_id, false; return;
  end if;
  if v_kind <> 'GENERAL' then
    raise exception using errcode = '55000', message = 'only general table seating can be cancelled';
  end if;
  if v_status <> 'OPEN' then
    raise exception using errcode = '55000', message = 'table session is not open';
  end if;
  if exists (
    select 1 from public.orders o join public.order_items oi on oi.order_id = o.id
    where o.table_session_id = p_table_session_id and o.status = 'CONFIRMED' and oi.quantity > oi.cancelled_quantity
  ) then
    raise exception using errcode = '55000', message = 'seating with active orders cannot be cancelled';
  end if;
  if exists (select 1 from public.payments p where p.table_session_id = p_table_session_id)
    or exists (select 1 from public.benefit_applications ba where ba.table_session_id = p_table_session_id and ba.revoked_at is null)
    or coalesce((select sum(ct.delta) from public.coin_transactions ct where ct.table_session_id = p_table_session_id), 0) <> 0
  then
    raise exception using errcode = '55000', message = 'seating with payments, benefits or coins cannot be cancelled';
  end if;

  update public.table_sessions
  set status = 'CANCELLED', closed_at = now(), closed_by_staff_id = p_staff_id, version = version + 1
  where id = p_table_session_id;

  insert into public.audit_logs(actor_staff_id, action, entity_type, entity_id, before_data, after_data)
  values (p_staff_id, 'TABLE_SEATING_CANCELLED', 'table_session', p_table_session_id::text,
    jsonb_build_object('status', v_status, 'physicalTableId', v_table), jsonb_build_object('status', 'CANCELLED'));

  return query select p_table_session_id, true;
end;
$$;

revoke all on function public.cancel_empty_table_session(uuid, uuid) from public, anon, authenticated;
grant execute on function public.cancel_empty_table_session(uuid, uuid) to service_role;
