create or replace function public.admin_operational_overview()
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  if not private.is_admin() then
    raise exception using errcode = '42501', message = 'active administrator access is required';
  end if;

  with
  table_rows as (
    select
      t.id,
      t.code,
      t.label,
      t.kind::text as kind,
      t.display_status,
      t.unpaid_amount,
      t.opened_at,
      t.next_reservation_at
    from public.table_overview t
    where t.is_active
  ),
  table_summary as (
    select
      count(*)::integer as total,
      count(*) filter (where display_status = 'EMPTY')::integer as empty_count,
      count(*) filter (where display_status = 'OCCUPIED')::integer as occupied_count,
      count(*) filter (where display_status = 'CHECKOUT_PENDING')::integer as checkout_pending_count,
      count(*) filter (where display_status = 'RESERVED')::integer as reserved_count,
      coalesce(sum(unpaid_amount), 0)::integer as unpaid_gross_amount
    from table_rows
  ),
  payment_summary as (
    select
      count(*)::integer as completed_count,
      coalesce(sum(gross_amount), 0)::integer as gross_amount,
      coalesce(sum(member_discount_amount), 0)::integer as member_discount_amount,
      coalesce(sum(manual_discount_amount), 0)::integer as manual_discount_amount,
      coalesce(sum(collected_amount), 0)::integer as collected_amount,
      count(*) filter (where settlement_status = 'PROVISIONAL')::integer as provisional_count,
      coalesce(sum(owner_share_amount) filter (where settlement_status = 'PROVISIONAL'), 0)::integer
        as provisional_owner_share_amount
    from public.payments
    where status = 'COMPLETED'
  ),
  benefit_summary as (
    select
      count(*) filter (where ba.benefit_type = 'MEMBER_PERCENT')::integer
        as member_percent_count,
      coalesce(sum(ba.amount) filter (where ba.benefit_type = 'MEMBER_PERCENT'), 0)::integer
        as member_percent_amount,
      count(*) filter (where ba.benefit_type = 'MEMBER_DRINK_SERVICE')::integer
        as member_drink_count,
      coalesce(sum(ba.amount) filter (where ba.benefit_type = 'MEMBER_DRINK_SERVICE'), 0)::integer
        as member_drink_amount,
      count(*) filter (where ba.benefit_type = 'MANUAL_AMOUNT')::integer
        as manual_count,
      coalesce(sum(ba.amount) filter (where ba.benefit_type = 'MANUAL_AMOUNT'), 0)::integer
        as manual_amount,
      coalesce(sum(greatest(
        ba.coin_reclaim_required_quantity - coalesce(bcr.quantity, 0),
        0
      )), 0)::integer as pending_coin_reclaim_quantity
    from public.benefit_applications ba
    left join public.benefit_coin_reclaims bcr
      on bcr.benefit_application_id = ba.id
    where ba.revoked_at is null
  ),
  coin_summary as (
    select
      coalesce(sum(delta) filter (where transaction_type = 'EARN'), 0)::integer as earned,
      coalesce(-sum(delta) filter (where transaction_type = 'REDEEM'), 0)::integer as redeemed,
      coalesce(sum(delta) filter (where transaction_type in ('ADJUST', 'CORRECTION')), 0)::integer
        as net_adjustments,
      coalesce(sum(delta), 0)::integer as net_balance
    from public.coin_transactions
  ),
  coin_reward_summary as (
    select
      coalesce(sum(oi.quantity - oi.cancelled_quantity), 0)::integer as item_quantity,
      coalesce(sum(
        oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)
      ), 0)::integer as reference_amount
    from public.orders o
    join public.order_items oi on oi.order_id = o.id
    where o.status = 'CONFIRMED'
      and oi.item_type = 'COIN_REWARD'
  ),
  meeting_summary as (
    select
      count(*) filter (where status not in ('CLOSED', 'CANCELLED'))::integer
        as active_count,
      count(*) filter (where deposit_confirmed and status <> 'CANCELLED')::integer
        as deposit_confirmed_count,
      coalesce(sum(deposit_amount) filter (
        where deposit_confirmed and status <> 'CANCELLED'
      ), 0)::integer as confirmed_deposit_amount
    from public.meeting_reservations
  ),
  meeting_status_counts as (
    select coalesce(jsonb_object_agg(status::text, status_count), '{}'::jsonb) as counts
    from (
      select status, count(*)::integer as status_count
      from public.meeting_reservations
      group by status
    ) grouped
  ),
  meeting_included_summary as (
    select coalesce(sum(mri.unit_price_snapshot * mri.quantity), 0)::integer as reference_amount
    from public.meeting_reservation_items mri
    join public.meeting_reservations mr on mr.id = mri.meeting_reservation_id
    where mr.status <> 'CANCELLED'
  ),
  setting_summary as (
    select count(*) filter (where status = 'UNCONFIRMED')::integer as unconfirmed_count
    from public.app_settings
  )
  select jsonb_build_object(
    'generatedAt', now(),
    'tables', jsonb_build_object(
      'total', ts.total,
      'empty', ts.empty_count,
      'occupied', ts.occupied_count,
      'checkoutPending', ts.checkout_pending_count,
      'reserved', ts.reserved_count,
      'unpaidGrossAmount', ts.unpaid_gross_amount,
      'items', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', tr.id,
          'code', tr.code,
          'label', tr.label,
          'kind', tr.kind,
          'status', tr.display_status,
          'unpaidAmount', tr.unpaid_amount,
          'openedAt', tr.opened_at,
          'nextReservationAt', tr.next_reservation_at
        ) order by tr.code)
        from table_rows tr
      ), '[]'::jsonb)
    ),
    'payments', jsonb_build_object(
      'completedCount', ps.completed_count,
      'grossAmount', ps.gross_amount,
      'memberDiscountAmount', ps.member_discount_amount,
      'manualDiscountAmount', ps.manual_discount_amount,
      'collectedAmount', ps.collected_amount
    ),
    'benefits', jsonb_build_object(
      'memberPercentCount', bs.member_percent_count,
      'memberPercentAmount', bs.member_percent_amount,
      'memberDrinkCount', bs.member_drink_count,
      'memberDrinkAmount', bs.member_drink_amount,
      'manualCount', bs.manual_count,
      'manualAmount', bs.manual_amount,
      'pendingCoinReclaimQuantity', bs.pending_coin_reclaim_quantity
    ),
    'coins', jsonb_build_object(
      'earned', cs.earned,
      'redeemed', cs.redeemed,
      'netAdjustments', cs.net_adjustments,
      'netBalance', cs.net_balance,
      'rewardItemQuantity', crs.item_quantity
    ),
    'meetings', jsonb_build_object(
      'activeCount', ms.active_count,
      'depositConfirmedCount', ms.deposit_confirmed_count,
      'statusCounts', msc.counts
    ),
    'unconfirmed', jsonb_build_object(
      'provisionalPaymentCount', ps.provisional_count,
      'provisionalOwnerShareAmount', ps.provisional_owner_share_amount,
      'coinRewardReferenceAmount', crs.reference_amount,
      'meetingIncludedReferenceAmount', mis.reference_amount,
      'confirmedMeetingDepositAmount', ms.confirmed_deposit_amount,
      'unconfirmedSettingCount', ss.unconfirmed_count
    )
  )
  into v_result
  from table_summary ts
  cross join payment_summary ps
  cross join benefit_summary bs
  cross join coin_summary cs
  cross join coin_reward_summary crs
  cross join meeting_summary ms
  cross join meeting_status_counts msc
  cross join meeting_included_summary mis
  cross join setting_summary ss;

  return v_result;
end;
$$;

revoke all on function public.admin_operational_overview() from public, anon, authenticated;
grant execute on function public.admin_operational_overview() to authenticated, service_role;

comment on function public.admin_operational_overview() is
  'Read-only Phase 7 administrator overview. Unconfirmed settlement references are returned separately.';
