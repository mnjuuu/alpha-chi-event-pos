-- Phase 7 settlement read model. This function deliberately separates
-- confirmed general-sales policy from every unconfirmed settlement input.

create or replace function public.admin_settlement_overview()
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
  completed_payments as (
    select p.*, pt.kind, ts.meeting_reservation_id
    from public.payments p
    join public.table_sessions ts on ts.id = p.table_session_id
    join public.physical_tables pt on pt.id = ts.physical_table_id
    where p.status = 'COMPLETED'
  ),
  general_payments as (
    select * from completed_payments where kind = 'GENERAL'
  ),
  meeting_payments as (
    select * from completed_payments where kind = 'MEETING'
  ),
  member_percent as (
    select coalesce(sum(ba.amount), 0)::integer as amount
    from public.benefit_applications ba
    where ba.benefit_type = 'MEMBER_PERCENT'
      and ba.revoked_at is null
      and exists (
        select 1 from general_payments gp where gp.table_session_id = ba.table_session_id
      )
  ),
  general_summary as (
    select
      count(*)::integer as payment_count,
      coalesce(sum(gross_amount), 0)::integer as gross_amount,
      coalesce(sum(collected_amount), 0)::integer as collected_amount,
      coalesce(sum(owner_share_amount), 0)::integer as owner_share_amount,
      coalesce(sum(collected_amount - owner_share_amount), 0)::integer as cash_remainder_before_expenses
    from general_payments
  ),
  manual_summary as (
    select
      count(*) filter (where manual_discount_amount > 0)::integer as payment_count,
      coalesce(sum(manual_discount_amount), 0)::integer as amount
    from general_payments
  ),
  coin_reward_summary as (
    select
      coalesce(sum(oi.quantity - oi.cancelled_quantity), 0)::integer as quantity,
      coalesce(sum(oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)), 0)::integer
        as reference_amount
    from public.orders o
    join public.order_items oi on oi.order_id = o.id
    where o.status = 'CONFIRMED' and oi.item_type = 'COIN_REWARD'
  ),
  meeting_summary as (
    select
      count(*)::integer as payment_count,
      coalesce(sum(gross_amount), 0)::integer as additional_order_collected_amount
    from meeting_payments
  ),
  meeting_deposits as (
    select
      count(*) filter (where deposit_confirmed and status <> 'CANCELLED')::integer as confirmed_count,
      coalesce(sum(deposit_amount) filter (
        where deposit_confirmed and status <> 'CANCELLED'
      ), 0)::integer as confirmed_amount
    from public.meeting_reservations
  ),
  meeting_included as (
    select coalesce(sum(mri.unit_price_snapshot * mri.quantity), 0)::integer as reference_amount
    from public.meeting_reservation_items mri
    join public.meeting_reservations mr on mr.id = mri.meeting_reservation_id
    where mr.status <> 'CANCELLED'
  ),
  expense_summary as (
    select coalesce(sum(amount), 0)::integer as recorded_amount from public.expenses
  )
  select jsonb_build_object(
    'generatedAt', now(),
    'confirmedGeneral', jsonb_build_object(
      'paymentCount', gs.payment_count,
      'grossAmount', gs.gross_amount,
      'memberPercentClubBurdenAmount', mp.amount,
      'collectedAmount', gs.collected_amount,
      'ownerShareAmount', gs.owner_share_amount,
      'cashRemainderBeforeExpenses', gs.cash_remainder_before_expenses,
      'ownerSharePolicy', 'GROSS_BEFORE_DISCOUNT_50_PERCENT',
      'memberPercentPolicy', 'CLUB_FULL'
    ),
    'recordedExpenses', jsonb_build_object(
      'amount', es.recorded_amount,
      'includedInFinalSettlement', false
    ),
    'unconfirmed', jsonb_build_object(
      'manualDiscountPaymentCount', ms.payment_count,
      'manualDiscountAmount', ms.amount,
      'coinRewardQuantity', crs.quantity,
      'coinRewardReferenceAmount', crs.reference_amount,
      'meetingPaymentCount', mts.payment_count,
      'meetingAdditionalOrderCollectedAmount', mts.additional_order_collected_amount,
      'meetingConfirmedDepositCount', md.confirmed_count,
      'meetingConfirmedDepositAmount', md.confirmed_amount,
      'meetingIncludedReferenceAmount', mi.reference_amount
    ),
    'finalSettlement', jsonb_build_object(
      'available', false,
      'reason', 'UNCONFIRMED_POLICIES_REMAIN'
    )
  ) into v_result
  from general_summary gs
  cross join member_percent mp
  cross join manual_summary ms
  cross join coin_reward_summary crs
  cross join meeting_summary mts
  cross join meeting_deposits md
  cross join meeting_included mi
  cross join expense_summary es;

  return v_result;
end;
$$;

revoke all on function public.admin_settlement_overview() from public, anon, authenticated;
grant execute on function public.admin_settlement_overview() to authenticated, service_role;

comment on function public.admin_settlement_overview() is
  'Administrator-only read model separating confirmed general settlement policy from unconfirmed inputs.';
