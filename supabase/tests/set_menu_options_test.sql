begin;
select plan(28);

select is((select count(*) from public.menu_items where category = 'SET' and coin_redeem_cost = 3), 6::bigint, 'all six set menus cost three coins');
select is((select count(*) from public.menu_items where category <> 'SET' and coin_redeem_cost is not null), 7::bigint, 'non-set redemption policies are unchanged');
select ok(not has_function_privilege('authenticated', 'public.redeem_coins_with_options(uuid,uuid,smallint,jsonb,uuid,text)', 'execute'), 'authenticated clients cannot call option redemption directly');

insert into public.physical_tables(id, code, label, zone, kind, capacity, x, y, width, height)
values ('e1000000-0000-4000-8000-000000000001', 'X77', 'set option test', 'X', 'GENERAL', 4, 1, 1, 10, 10);
insert into public.table_sessions(id, physical_table_id, opened_by_staff_id)
values ('e2000000-0000-4000-8000-000000000001', 'e1000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001');

set local role service_role;

select throws_ok(
  $$ select * from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000023","quantity":1}]', null, 'setopt-a-missing') $$,
  '22023', 'SET-A chicken flavor is required', 'A set rejects a missing flavor'
);
select throws_ok(
  $$ select * from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000023","quantity":1,"options":{"chickenFlavor":"BAD"}}]', null, 'setopt-a-invalid') $$,
  '22023', 'invalid SET-A chicken flavor', 'A set rejects an invalid flavor'
);

select results_eq(
  $$ select was_created from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000023","quantity":1,"options":{"chickenFlavor":"BASIC"}}]', null, 'setopt-a-basic') $$,
  array[true], 'A set accepts basic flavor'
);
select results_eq(
  $$ select was_created from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000023","quantity":1,"options":{"chickenFlavor":"SOY"}}]', null, 'setopt-a-soy') $$,
  array[true], 'A set accepts soy flavor'
);
select results_eq(
  $$ select was_created from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000023","quantity":1,"options":{"chickenFlavor":"SPICY"}}]', null, 'setopt-a-spicy') $$,
  array[true], 'A set accepts spicy flavor'
);
select is((select option_snapshot ->> 'chickenFlavorLabel' from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'setopt-a-soy'), '간장', 'A flavor label is snapshotted');

select throws_ok(
  $$ select * from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000028","quantity":1,"options":{"dessertType":"SORBET"}}]', null, 'setopt-f-missing') $$,
  '22023', 'SET-F dessert selection is required', 'F set rejects a missing detail'
);
select throws_ok(
  $$ select * from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000028","quantity":1,"options":{"dessertType":"SORBET","dessertMenuItemId":"20000000-0000-4000-8000-000000000021"}}]', null, 'setopt-f-cross') $$,
  '22023', 'invalid SET-F sorbet selection', 'F set rejects a cross-type combination'
);

select results_eq(
  $$ select was_created from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000028","quantity":1,"options":{"dessertType":"SORBET","dessertMenuItemId":"20000000-0000-4000-8000-000000000019"}}]', null, 'setopt-f-sorbet-a') $$,
  array[true], 'F set accepts A sorbet'
);
select results_eq(
  $$ select was_created from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000028","quantity":1,"options":{"dessertType":"SORBET","dessertMenuItemId":"20000000-0000-4000-8000-000000000020"}}]', null, 'setopt-f-sorbet-b') $$,
  array[true], 'F set accepts B sorbet'
);
select results_eq(
  $$ select was_created from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000028","quantity":1,"options":{"dessertType":"BINGSU","dessertMenuItemId":"20000000-0000-4000-8000-000000000021"}}]', null, 'setopt-f-bingsu-mango') $$,
  array[true], 'F set accepts registered mango bingsu'
);
select results_eq(
  $$ select was_created from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000028","quantity":1,"options":{"dessertType":"BINGSU","dessertMenuItemId":"20000000-0000-4000-8000-000000000022"}}]', null, 'setopt-f-bingsu-blueberry') $$,
  array[true], 'F set accepts registered blueberry bingsu'
);
select is((select option_snapshot ->> 'dessertMenuName' from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'setopt-f-bingsu-mango'), '양푼망고빙수', 'F dessert name is snapshotted');
select is((select option_snapshot ->> 'dessertTypeLabel' from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'setopt-f-bingsu-mango'), '빙수류', 'F dessert type is snapshotted');

select results_eq(
  $$ select required_quantity from public.record_order_item_fulfillment(
    (select oi.id from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'setopt-f-bingsu-mango'),
    '20000000-0000-4000-8000-000000000021'::uuid, 1::smallint, '00000000-0000-4000-8000-000000000001'::uuid, 'setopt-f-fulfill-selected'
  ) $$,
  array[1], 'selected F dessert can be fulfilled'
);
select throws_ok(
  $$ select * from public.record_order_item_fulfillment(
    (select oi.id from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'setopt-f-bingsu-mango'),
    '20000000-0000-4000-8000-000000000019'::uuid, 1::smallint, '00000000-0000-4000-8000-000000000001'::uuid, 'setopt-f-fulfill-wrong'
  ) $$,
  '22023', 'menu item is not a component of this set', 'unselected F dessert cannot be fulfilled'
);

select throws_ok(
  $$ select * from public.redeem_coins('e2000000-0000-4000-8000-000000000001'::uuid, '20000000-0000-4000-8000-000000000023'::uuid, 1::smallint, '00000000-0000-4000-8000-000000000001'::uuid, 'setopt-redeem-missing') $$,
  '22023', 'SET-A chicken flavor is required', 'legacy redemption rejects missing A options'
);
select results_eq(
  $$ select coin_delta from public.redeem_coins_with_options(
    'e2000000-0000-4000-8000-000000000001'::uuid, '20000000-0000-4000-8000-000000000023'::uuid, 1::smallint,
    '{"chickenFlavor":"SOY"}'::jsonb, '00000000-0000-4000-8000-000000000001'::uuid, 'setopt-redeem-a'
  ) $$,
  array[-3], 'A set redemption costs three coins even with insufficient balance'
);
select results_eq(
  $$ select was_recorded from public.redeem_coins_with_options(
    'e2000000-0000-4000-8000-000000000001'::uuid, '20000000-0000-4000-8000-000000000023'::uuid, 1::smallint,
    '{"chickenFlavor":"SOY"}'::jsonb, '00000000-0000-4000-8000-000000000001'::uuid, 'setopt-redeem-a'
  ) $$,
  array[false], 'duplicate set redemption is idempotent'
);
select is((select count(*) from public.coin_transactions where idempotency_key = 'setopt-redeem-a'), 1::bigint, 'duplicate redemption creates one ledger row');
select is((select coin_redeem_cost_snapshot from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'setopt-redeem-a'), 3::smallint, 'set redemption cost is snapshotted');
select is((select option_snapshot ->> 'chickenFlavorLabel' from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'setopt-redeem-a'), '간장', 'coin redemption preserves A flavor');

update public.menu_items set coin_redeem_cost = 4 where sku = 'SET-A';
select is((select coin_redeem_cost_snapshot from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'setopt-redeem-a'), 3::smallint, 'past redemption snapshot is not changed by later policy edits');
select results_eq(
  $$ select was_created from public.place_order('e2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '[{"menu_item_id":"20000000-0000-4000-8000-000000000001","quantity":1}]', null, 'setopt-normal-food') $$,
  array[true], 'ordinary menu orders remain valid without options'
);
select is((select option_snapshot from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'setopt-normal-food'), '{}'::jsonb, 'ordinary menu keeps an empty option snapshot');

reset role;
select * from finish();
rollback;
