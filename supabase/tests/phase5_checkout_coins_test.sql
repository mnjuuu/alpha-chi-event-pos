begin;
-- Fixture: these scenarios were written around FOOD-001/002, which are now
-- hidden from the lineup. Re-enable them inside this rolled-back test only.
update public.menu_items set is_active = true where sku in ('FOOD-001', 'FOOD-002');
select plan(40);

select ok(not has_function_privilege('anon', 'public.complete_checkout(uuid,integer,boolean,uuid,text)', 'execute'), 'anon cannot complete checkout');
select ok(not has_function_privilege('authenticated', 'public.complete_checkout(uuid,integer,boolean,uuid,text)', 'execute'), 'authenticated cannot complete checkout directly');
select ok(not has_function_privilege('authenticated', 'public.record_coin_issue(uuid,smallint,uuid,text)', 'execute'), 'authenticated cannot issue coins directly');
select ok(not has_function_privilege('authenticated', 'public.adjust_coins(uuid,smallint,text,uuid,text)', 'execute'), 'authenticated cannot adjust coins directly');
select ok(not has_function_privilege('authenticated', 'public.redeem_coins(uuid,uuid,smallint,uuid,text)', 'execute'), 'authenticated cannot redeem coins directly');
select is((select status::text from public.app_settings where key = 'member_discount_rounding'), 'CONFIRMED', '10 percent coupon rounding policy is confirmed');

insert into public.table_sessions(id, physical_table_id, opened_by_staff_id)
values (
  '98000000-0000-4000-8000-000000000001',
  '10000000-0000-4000-8000-000000000003',
  '00000000-0000-4000-8000-000000000001'
), (
  '98000000-0000-4000-8000-000000000002',
  '10000000-0000-4000-8000-000000000005',
  '00000000-0000-4000-8000-000000000001'
);

set local role service_role;

select results_eq(
  $$ select was_created from public.place_order(
    '98000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2},{"menu_item_id":"20000000-0000-4000-8000-000000000001","quantity":1}]'::jsonb,
    null, 'phase5-order-0001'
  ) $$,
  array[true], 'paid order is created'
);
select is((select coin_earn_per_unit_snapshot from public.order_items where menu_item_id = '20000000-0000-4000-8000-000000000029' and order_id = (select id from public.orders where idempotency_key = 'phase5-order-0001')), 1::smallint, 'coin earn policy is snapshotted on paid item');

select throws_ok(
  $$ select * from public.record_coin_issue(
    (select id from public.order_items where menu_item_id = '20000000-0000-4000-8000-000000000029' and order_id = (select id from public.orders where idempotency_key = 'phase5-order-0001')),
    1::smallint, '00000000-0000-4000-8000-000000000001', 'phase5-coin-too-early'
  ) $$,
  '22023', 'coin issue exceeds eligible quantity', 'manual issue cannot add coins beyond the confirmed order'
);

select results_eq(
  $$ select fulfilled_quantity from public.record_order_item_fulfillment(
    (select id from public.order_items where menu_item_id = '20000000-0000-4000-8000-000000000029' and order_id = (select id from public.orders where idempotency_key = 'phase5-order-0001')),
    null, 2::smallint, '00000000-0000-4000-8000-000000000001', 'phase5-fulfill-soju'
  ) $$,
  array[2], 'fulfilled liquor quantity is recorded'
);
select is((select sum(delta)::integer from public.coin_transactions where order_item_id = (select id from public.order_items where menu_item_id = '20000000-0000-4000-8000-000000000029' and order_id = (select id from public.orders where idempotency_key = 'phase5-order-0001')) and transaction_type = 'EARN'), 2, 'liquor earns one coin per bottle at order confirmation');
select results_eq(
  $$ select was_created from public.place_order(
    '98000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2},{"menu_item_id":"20000000-0000-4000-8000-000000000001","quantity":1}]'::jsonb,
    null, 'phase5-order-0001'
  ) $$,
  array[false], 'order replay is idempotent'
);
select is((select count(*) from public.coin_transactions ct join public.order_items oi on oi.id = ct.order_item_id join public.orders o on o.id = oi.order_id where o.idempotency_key = 'phase5-order-0001' and ct.transaction_type = 'EARN'), 2::bigint, 'order replay does not issue coins twice');

select results_eq(
  $$ select coin_delta from public.adjust_coins(
    '98000000-0000-4000-8000-000000000001', -10::smallint, '현장 회수',
    '00000000-0000-4000-8000-000000000001', 'phase5-adjust-minus'
  ) $$,
  array[-10], 'all staff can record a negative adjustment with reason'
);
select is((select reason from public.coin_transactions where idempotency_key = 'phase5-adjust-minus'), '현장 회수', 'manual adjustment reason is retained');
select results_eq(
  $$ select coin_delta from public.adjust_coins(
    '98000000-0000-4000-8000-000000000001', 3::smallint, '현장 추가 지급',
    '00000000-0000-4000-8000-000000000001', 'phase5-adjust-plus'
  ) $$,
  array[3], 'all staff can also record a positive adjustment with reason'
);
select throws_ok(
  $$ select * from public.adjust_coins(
    '98000000-0000-4000-8000-000000000002', 1::smallint, '미팅 지급 시도',
    '00000000-0000-4000-8000-000000000001', 'phase5-meeting-adjust'
  ) $$,
  '55000', 'meeting sessions do not use coins', 'meeting sessions reject coin adjustments'
);
select throws_ok(
  $$ select * from public.redeem_coins(
    '98000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000031',
    1::smallint, '00000000-0000-4000-8000-000000000001', 'phase5-meeting-redeem'
  ) $$,
  '55000', 'meeting sessions do not use coins', 'meeting sessions reject coin redemption'
);
select results_eq(
  $$ select coin_delta from public.redeem_coins(
    '98000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000031',
    1::smallint, '00000000-0000-4000-8000-000000000001', 'phase5-redeem-cola'
  ) $$,
  array[-5], 'drink redemption costs five coins even with insufficient balance'
);
select is((select unit_price_snapshot from public.order_items where item_type = 'COIN_REWARD'), 0, 'coin reward is a zero-charge order item');
select is((select coin_earn_per_unit_snapshot from public.order_items where item_type = 'COIN_REWARD'), 0::smallint, 'coin reward cannot re-earn coins');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id = '98000000-0000-4000-8000-000000000001'), -9, 'coin ledger may have a negative balance');

select results_eq(
  $$ select was_started from public.begin_checkout(
    '98000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001'
  ) $$,
  array[true], 'checkout starts and locks operational changes'
);
select throws_ok(
  $$ select * from public.place_order(
    '98000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000031","quantity":1}]'::jsonb,
    null, 'phase5-order-locked'
  ) $$,
  '55000', 'table session is not open for orders', 'checkout pending blocks new orders'
);
select results_eq(
  $$ select amount from public.apply_member_liquor_service(
    '98000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    'phase5-benefit-0001'
  ) $$,
  array[10000], 'liquor member service applies exactly ten thousand won'
);
select is((select sum(quantity)::integer from public.benefit_allocations where benefit_application_id = (select id from public.benefit_applications where idempotency_key = 'phase5-benefit-0001')), 2, 'member service allocates exactly two existing liquor units');
select is((select count(*) from public.order_items oi join public.orders o on o.id = oi.order_id where o.table_session_id = '98000000-0000-4000-8000-000000000001'), 3::bigint, 'member service does not add a physical menu item');
select results_eq(
  $$ select coin_reclaim_warning from public.apply_member_liquor_service(
    '98000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    'phase5-benefit-0001'
  ) $$,
  array[2], 'member service warns about already-issued liquor coins'
);
select is((select count(*) from public.benefit_applications where table_session_id = '98000000-0000-4000-8000-000000000001' and revoked_at is null), 1::bigint, 'duplicate benefit does not create another row');

select results_eq(
  $$ select revoked_benefits from public.reopen_checkout(
    '98000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', '추가 주문 요청'
  ) $$,
  array[1], 'reopening checkout revokes active benefits'
);
select is((select status::text from public.table_sessions where id = '98000000-0000-4000-8000-000000000001'), 'OPEN', 'reopened session accepts operations again');

do $$ begin
  perform * from public.begin_checkout(
    '98000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001'
  );
  perform * from public.apply_member_liquor_service(
    '98000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    'phase5-benefit-0002'
  );
end $$;

select results_eq(
  $$ select reclaimed_quantity from public.confirm_member_liquor_coin_reclaim(
    (select id from public.benefit_applications where idempotency_key = 'phase5-benefit-0002'),
    '00000000-0000-4000-8000-000000000001', 'phase5-reclaim-0002'
  ) $$,
  array[2], 'physical coins must be explicitly confirmed as reclaimed'
);

select throws_ok(
  format(
    'select * from public.complete_checkout(%L, %s, true, %L, %L)',
    '98000000-0000-4000-8000-000000000001',
    (select version - 1 from public.table_sessions where id = '98000000-0000-4000-8000-000000000001'),
    '00000000-0000-4000-8000-000000000001', 'phase5-payment-stale'
  ),
  '40001', 'table session changed during checkout', 'stale checkout version is rejected'
);
select throws_ok(
  format(
    'select * from public.complete_checkout(%L, %s, false, %L, %L)',
    '98000000-0000-4000-8000-000000000001',
    (select version from public.table_sessions where id = '98000000-0000-4000-8000-000000000001'),
    '00000000-0000-4000-8000-000000000001', 'phase5-payment-unconfirmed'
  ),
  '22023', 'bank transfer confirmation is required', 'payment requires explicit bank transfer confirmation'
);
select results_eq(
  format(
    'select collected_amount from public.complete_checkout(%L, %s, true, %L, %L)',
    '98000000-0000-4000-8000-000000000001',
    (select version from public.table_sessions where id = '98000000-0000-4000-8000-000000000001'),
    '00000000-0000-4000-8000-000000000001', 'phase5-payment-0001'
  ),
  array[11900], 'payment deducts confirmed member benefit from paid gross'
);
select is((select gross_amount from public.payments where idempotency_key = 'phase5-payment-0001'), 21900, 'gross excludes zero-charge coin reward');
select is((select owner_share_amount from public.payments where idempotency_key = 'phase5-payment-0001'), 10950, 'owner share is 50 percent of gross before discount');
select is((select status::text from public.table_sessions where id = '98000000-0000-4000-8000-000000000001'), 'CLOSED', 'payment and session close are atomic');
select results_eq(
  $$ select was_completed from public.complete_checkout(
    '98000000-0000-4000-8000-000000000001', 1, true,
    '00000000-0000-4000-8000-000000000001', 'phase5-payment-0001'
  ) $$,
  array[false], 'duplicate payment request returns the existing payment'
);
select is((select count(*) from public.payments where table_session_id = '98000000-0000-4000-8000-000000000001'), 1::bigint, 'idempotent payment creates one completed row');

reset role;
select * from finish();
rollback;
