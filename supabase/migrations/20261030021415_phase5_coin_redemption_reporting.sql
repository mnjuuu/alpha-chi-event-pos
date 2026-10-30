-- Preserve the ordinary selling price independently from the zero-won charge
-- recorded for coin redemptions. This is reporting evidence only: settlement
-- allocation remains explicitly unconfirmed.

alter table public.order_items
add column reference_unit_price_snapshot integer
check (reference_unit_price_snapshot is null or reference_unit_price_snapshot >= 0);

update public.order_items oi
set reference_unit_price_snapshot = case
  when oi.unit_price_snapshot > 0 then oi.unit_price_snapshot
  else mi.price
end
from public.menu_items mi
where oi.item_type = 'COIN_REWARD'
  and mi.id = oi.menu_item_id
  and oi.reference_unit_price_snapshot is null;

alter table public.order_items
add constraint order_items_coin_reward_reference_price_check check (
  item_type <> 'COIN_REWARD' or reference_unit_price_snapshot is not null
);

create or replace function private.capture_coin_reward_reference_price()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.item_type = 'COIN_REWARD' then
    select mi.price
    into new.reference_unit_price_snapshot
    from public.menu_items mi
    where mi.id = new.menu_item_id;

    if new.reference_unit_price_snapshot is null then
      raise exception using errcode = '22023', message = 'coin reward reference price is required';
    end if;
  else
    new.reference_unit_price_snapshot := null;
  end if;
  return new;
end;
$$;

revoke all on function private.capture_coin_reward_reference_price() from public, anon, authenticated;

create trigger order_items_capture_coin_reward_reference_price
before insert on public.order_items
for each row execute function private.capture_coin_reward_reference_price();

comment on column public.order_items.reference_unit_price_snapshot is
  'Ordinary menu selling price captured when a zero-won coin redemption order item is created; not a settlement allocation.';

create or replace function public.admin_coin_redemption_overview()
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

  with fulfilled_redemptions as (
    select
      oi.menu_item_id,
      oi.menu_name_snapshot,
      oi.reference_unit_price_snapshot,
      oi.coin_redeem_cost_snapshot,
      f.quantity,
      f.fulfilled_at,
      f.fulfilled_by_staff_id,
      s.display_name as staff_display_name,
      o.table_session_id,
      pt.code as table_code,
      ts.opened_at as session_opened_at
    from public.order_item_fulfillments f
    join public.order_items oi on oi.id = f.order_item_id
    join public.orders o on o.id = oi.order_id
    join public.table_sessions ts on ts.id = o.table_session_id
    join public.physical_tables pt on pt.id = ts.physical_table_id
    join public.staff s on s.id = f.fulfilled_by_staff_id
    where oi.item_type = 'COIN_REWARD'
      and o.status = 'CONFIRMED'
  ), details as (
    select coalesce(jsonb_agg(jsonb_build_object(
      'menuItemId', fr.menu_item_id,
      'menuName', fr.menu_name_snapshot,
      'quantity', fr.quantity,
      'ordinaryUnitPrice', fr.reference_unit_price_snapshot,
      'ordinaryPriceEquivalent', fr.reference_unit_price_snapshot * fr.quantity,
      'coinsUsed', fr.coin_redeem_cost_snapshot * fr.quantity,
      'tableCode', fr.table_code,
      'tableSessionId', fr.table_session_id,
      'sessionOpenedAt', fr.session_opened_at,
      'fulfilledAt', fr.fulfilled_at,
      'staffId', fr.fulfilled_by_staff_id,
      'staffDisplayName', fr.staff_display_name
    ) order by fr.fulfilled_at, fr.table_session_id), '[]'::jsonb) as rows
    from fulfilled_redemptions fr
  ), by_menu as (
    select coalesce(jsonb_agg(jsonb_build_object(
      'menuItemId', grouped.menu_item_id,
      'menuName', grouped.menu_name_snapshot,
      'totalQuantity', grouped.total_quantity,
      'totalOrdinaryPriceEquivalent', grouped.total_reference_amount,
      'totalCoinsUsed', grouped.total_coins_used
    ) order by grouped.menu_name_snapshot), '[]'::jsonb) as rows
    from (
      select
        fr.menu_item_id,
        fr.menu_name_snapshot,
        sum(fr.quantity)::integer as total_quantity,
        sum(fr.reference_unit_price_snapshot * fr.quantity)::integer as total_reference_amount,
        sum(fr.coin_redeem_cost_snapshot * fr.quantity)::integer as total_coins_used
      from fulfilled_redemptions fr
      group by fr.menu_item_id, fr.menu_name_snapshot
    ) grouped
  )
  select jsonb_build_object(
    'generatedAt', now(),
    'details', details.rows,
    'byMenu', by_menu.rows,
    'settlement', jsonb_build_object(
      'status', 'UNCONFIRMED',
      'includedInPaidSales', false,
      'includedInOwnerShare', false,
      'includedInClubShare', false
    )
  ) into v_result
  from details cross join by_menu;

  return v_result;
end;
$$;

revoke all on function public.admin_coin_redemption_overview() from public, anon, authenticated;
grant execute on function public.admin_coin_redemption_overview() to authenticated, service_role;

comment on function public.admin_coin_redemption_overview() is
  'Administrator-only fulfilled coin redemption detail and by-menu totals; all settlement allocation remains unconfirmed.';
