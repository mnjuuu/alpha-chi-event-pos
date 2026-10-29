create view public.table_overview
with (security_invoker = true)
as
select
  pt.id,
  pt.code,
  pt.label,
  pt.zone,
  pt.kind,
  pt.capacity,
  pt.is_active,
  pt.x,
  pt.y,
  pt.width,
  pt.height,
  active_session.id as active_session_id,
  active_session.status as active_session_status,
  active_session.opened_at,
  coalesce(active_session.unpaid_amount, 0)::integer as unpaid_amount,
  next_reservation.id as next_reservation_id,
  next_reservation.starts_at as next_reservation_at,
  case
    when active_session.status = 'CHECKOUT_PENDING' then 'CHECKOUT_PENDING'
    when active_session.status = 'OPEN' then 'OCCUPIED'
    when next_reservation.id is not null then 'RESERVED'
    else 'EMPTY'
  end::text as display_status
from public.physical_tables pt
left join lateral (
  select
    ts.id,
    ts.status,
    ts.opened_at,
    coalesce(sum(
      case
        when o.status = 'CONFIRMED' and oi.item_type = 'PAID'
          then oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)
        else 0
      end
    ), 0)::integer as unpaid_amount
  from public.table_sessions ts
  left join public.orders o on o.table_session_id = ts.id
  left join public.order_items oi on oi.order_id = o.id
  where ts.physical_table_id = pt.id
    and ts.status in ('OPEN', 'CHECKOUT_PENDING')
  group by ts.id, ts.status, ts.opened_at
  limit 1
) active_session on true
left join lateral (
  select mr.id, mr.starts_at
  from public.meeting_reservations mr
  where mr.physical_table_id = pt.id
    and mr.starts_at >= now()
    and mr.status not in ('CLOSED', 'CANCELLED')
  order by mr.starts_at
  limit 1
) next_reservation on active_session.id is null;

revoke all on public.table_overview from public, anon, authenticated;
grant select on public.table_overview to authenticated, service_role;

comment on view public.table_overview is
  'Phase 3 table-map summary. Uses security_invoker so underlying RLS remains enforced.';
