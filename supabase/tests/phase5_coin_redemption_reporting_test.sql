begin;
select plan(22);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_anonymous
) values
  ('99600000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', null, '', now(),
   '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true),
  ('99600000-0000-4000-8000-000000000002', 'authenticated', 'authenticated',
   'coin-report-admin@example.invalid', '', now(),
   '{"provider":"email","providers":["email"]}', '{}', now(), now(), false);

insert into public.admin_profiles(auth_user_id, email, is_active, mfa_required)
values ('99600000-0000-4000-8000-000000000002', 'coin-report-admin@example.invalid', true, false);

insert into public.physical_tables(id, code, label, zone, kind, capacity, x, y, width, height)
values ('99600000-0000-4000-8000-000000000010', 'Z79', 'coin report test', 'Z', 'GENERAL', 4, 1, 1, 10, 10);

insert into public.table_sessions(id, physical_table_id, opened_by_staff_id)
values (
  '99600000-0000-4000-8000-000000000020',
  '99600000-0000-4000-8000-000000000010',
  '00000000-0000-4000-8000-000000000001'
);

select ok(not has_function_privilege('anon', 'public.admin_coin_redemption_overview()', 'execute'),
  'anon cannot execute coin redemption overview');
select ok(has_function_privilege('authenticated', 'public.admin_coin_redemption_overview()', 'execute'),
  'authenticated reaches the administrator check');

set local role service_role;

select results_eq(
  $$ select coin_delta from public.redeem_coins(
    '99600000-0000-4000-8000-000000000020',
    '20000000-0000-4000-8000-000000000031',
    2::smallint,
    '00000000-0000-4000-8000-000000000001',
    'coin-report-redeem'
  ) $$,
  array[-10], 'two cola redemptions consume ten coins'
);

select is((select unit_price_snapshot from public.order_items where order_id =
  (select id from public.orders where idempotency_key = 'coin-report-redeem')), 0,
  'coin redemption remains a zero-won order item');
select is((select reference_unit_price_snapshot from public.order_items where order_id =
  (select id from public.orders where idempotency_key = 'coin-report-redeem')), 2000,
  'ordinary selling price is captured separately');
select is((select coin_redeem_cost_snapshot from public.order_items where order_id =
  (select id from public.orders where idempotency_key = 'coin-report-redeem')), 5::smallint,
  'coin cost is snapshotted');
select is((select coin_earn_per_unit_snapshot from public.order_items where order_id =
  (select id from public.orders where idempotency_key = 'coin-report-redeem')), 0::smallint,
  'coin redemption cannot earn coins');

select results_eq(
  $$ select fulfilled_quantity from public.record_order_item_fulfillment(
    (select oi.id from public.order_items oi join public.orders o on o.id = oi.order_id
      where o.idempotency_key = 'coin-report-redeem'),
    null, 1::smallint, '00000000-0000-4000-8000-000000000001', 'coin-report-fulfill-1'
  ) $$,
  array[1], 'first fulfillment is recorded'
);
select results_eq(
  $$ select fulfilled_quantity from public.record_order_item_fulfillment(
    (select oi.id from public.order_items oi join public.orders o on o.id = oi.order_id
      where o.idempotency_key = 'coin-report-redeem'),
    null, 1::smallint, '00000000-0000-4000-8000-000000000002', 'coin-report-fulfill-2'
  ) $$,
  array[2], 'second fulfillment is recorded by another staff member'
);

update public.menu_items
set price = 2500
where id = '20000000-0000-4000-8000-000000000031';

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"99600000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}', true);
select throws_ok('select public.admin_coin_redemption_overview()', '42501',
  'active administrator access is required', 'unverified employee session is rejected');

select set_config('request.jwt.claims',
  '{"sub":"99600000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":false}', true);
create temporary table coin_report_result(payload jsonb) on commit drop;
insert into coin_report_result select public.admin_coin_redemption_overview();

select is((select jsonb_array_length(payload->'details') from coin_report_result), 2,
  'each actual fulfillment remains individually auditable');
select is((select jsonb_array_length(payload->'byMenu') from coin_report_result), 1,
  'menu totals are available in one query');
select is((select (payload #>> '{byMenu,0,totalQuantity}')::integer from coin_report_result), 2,
  'menu total uses actually fulfilled quantity');
select is((select (payload #>> '{byMenu,0,totalOrdinaryPriceEquivalent}')::integer from coin_report_result), 4000,
  'menu total uses the redemption-time ordinary price snapshot');
select is((select (payload #>> '{byMenu,0,totalCoinsUsed}')::integer from coin_report_result), 10,
  'menu total reports coins used');
select is((select payload #>> '{details,0,tableCode}' from coin_report_result), 'Z79',
  'detail identifies the physical table');
select is((select payload #>> '{details,0,staffDisplayName}' from coin_report_result),
  (select display_name from public.staff where id = '00000000-0000-4000-8000-000000000001'),
  'detail identifies the fulfilling staff member');
select is((select payload #>> '{details,1,staffDisplayName}' from coin_report_result),
  (select display_name from public.staff where id = '00000000-0000-4000-8000-000000000002'),
  'separate fulfillments retain their own staff member');
select is((select payload #>> '{settlement,status}' from coin_report_result), 'UNCONFIRMED',
  'coin redemption settlement remains explicitly unconfirmed');
select is((select payload #>> '{settlement,includedInPaidSales}' from coin_report_result), 'false',
  'reference amount is not included in paid sales');
select is((select payload #>> '{settlement,includedInOwnerShare}' from coin_report_result), 'false',
  'reference amount is not assigned to owner share');
select is((select payload #>> '{settlement,includedInClubShare}' from coin_report_result), 'false',
  'reference amount is not assigned to club share');

select * from finish();
rollback;
