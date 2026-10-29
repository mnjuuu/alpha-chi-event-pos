begin;
select plan(25);

select ok(not has_function_privilege('anon', 'public.apply_member_percent_discount(uuid,uuid,text)', 'execute'), 'anon cannot apply member percent discount');
select ok(not has_function_privilege('authenticated', 'public.apply_member_percent_discount(uuid,uuid,text)', 'execute'), 'authenticated cannot apply member percent discount directly');
select ok(not has_function_privilege('authenticated', 'public.confirm_member_liquor_coin_reclaim(uuid,uuid,text)', 'execute'), 'authenticated cannot confirm physical coin reclaim directly');
select ok(not has_table_privilege('anon', 'public.benefit_coin_reclaims', 'select'), 'anon cannot read physical coin reclaim audit');
select ok(not has_table_privilege('authenticated', 'public.benefit_coin_reclaims', 'insert'), 'authenticated cannot forge physical coin reclaim audit');
select is((select status::text from public.app_settings where key = 'member_discount_rounding'), 'CONFIRMED', 'member percent rounding policy is confirmed');
select is((select value ->> 'mode' from public.app_settings where key = 'member_discount_rounding'), 'FLOOR_TO_WON', 'member percent discount floors below one won');

insert into public.table_sessions(id, physical_table_id, opened_by_staff_id)
values
  ('98100000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000004', '00000000-0000-4000-8000-000000000001'),
  ('98100000-0000-4000-8000-000000000002', '10000000-0000-4000-8000-000000000007', '00000000-0000-4000-8000-000000000001');

insert into public.menu_items(
  id, sku, name, category, price, coin_earn_per_unit, coin_redeem_cost
)
values (
  '20100000-0000-4000-8000-000000000001', 'TEST-FLOOR-11999',
  '원 미만 버림 테스트 메뉴', 'FOOD', 11999, 1, null
);

set local role service_role;

-- Percent coupon session: 11,999 paid + 0-won coin reward. The 1,199.9 won
-- discount must floor to 1,199; the reward must not enter the percentage basis.
do $$
declare v_reward uuid;
begin
  perform * from public.place_order(
    '98100000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20100000-0000-4000-8000-000000000001","quantity":1}]'::jsonb,
    null, 'review-percent-order'
  );
  perform * from public.adjust_coins(
    '98100000-0000-4000-8000-000000000001', 5::smallint, '테스트 교환 재원',
    '00000000-0000-4000-8000-000000000001', 'review-percent-coins'
  );
  select order_item_id into v_reward from public.redeem_coins(
    '98100000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000031',
    1::smallint, '00000000-0000-4000-8000-000000000001', 'review-percent-reward'
  );
  perform * from public.begin_checkout(
    '98100000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001'
  );
end $$;

select results_eq(
  $$ select amount from public.apply_member_percent_discount(
    '98100000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    'review-percent-benefit'
  ) $$,
  array[1199], '10 percent discount floors fractional won from paid gross only'
);
select is((select count(*) from public.order_items oi join public.orders o on o.id = oi.order_id where o.table_session_id = '98100000-0000-4000-8000-000000000001' and oi.item_type = 'COIN_REWARD' and oi.unit_price_snapshot = 0), 1::bigint, 'coin reward remains a zero-won item excluded from discount basis');
select throws_ok(
  $$ select * from public.apply_member_liquor_service(
    '98100000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    'review-percent-mutual-exclusion'
  ) $$,
  '23505', 'member benefit already applied', 'percent and liquor member coupons cannot overlap'
);
select results_eq(
  format(
    'select gross_amount, member_discount_amount, collected_amount, owner_share_amount from public.complete_checkout(%L, %s, true, %L, %L)',
    '98100000-0000-4000-8000-000000000001',
    (select version from public.table_sessions where id = '98100000-0000-4000-8000-000000000001'),
    '00000000-0000-4000-8000-000000000001', 'review-percent-payment'
  ),
  $$ values (11999, 1199, 10800, 5999) $$,
  'percent payment has exact gross, club discount, collection, and owner share'
);
select is((select settlement_status from public.payments where idempotency_key = 'review-percent-payment'), 'PROVISIONAL', 'customer payment completes while owner settlement stays provisional');
select is((select settlement_policy_snapshot ->> 'customer_payment_status' from public.payments where idempotency_key = 'review-percent-payment'), 'COMPLETED', 'payment snapshot separates completed customer payment');
select is((select settlement_policy_snapshot ->> 'coin_reward_settlement' from public.payments where idempotency_key = 'review-percent-payment'), 'UNCONFIRMED', 'unconfirmed coin reward settlement is preserved without blocking payment');
select is((select settlement_policy_snapshot ->> 'member_discount_responsibility' from public.payments where idempotency_key = 'review-percent-payment'), 'CLUB_FULL', 'club bears the entire member percent discount');

-- Liquor session: issue coins, apply/reopen/reapply, explicitly reclaim, then
-- reopen and prove reclaimed units may earn again before the next reapplication.
do $$
declare v_item uuid;
begin
  perform * from public.place_order(
    '98100000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000002',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2}]'::jsonb,
    null, 'review-liquor-order'
  );
  select oi.id into v_item from public.order_items oi join public.orders o on o.id = oi.order_id
  where o.idempotency_key = 'review-liquor-order';
  perform * from public.record_order_item_fulfillment(
    v_item, null, 2::smallint, '00000000-0000-4000-8000-000000000002', 'review-liquor-fulfill'
  );
  perform * from public.record_coin_issue(
    v_item, 2::smallint, '00000000-0000-4000-8000-000000000002', 'review-liquor-issue-1'
  );
  perform * from public.begin_checkout(
    '98100000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000002'
  );
end $$;

select results_eq(
  $$ select coin_reclaim_warning from public.apply_member_liquor_service(
    '98100000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000002',
    'review-liquor-benefit-1'
  ) $$,
  array[2], 'liquor benefit marks two issued physical coins as unreclaimed'
);
select is((select count(*) from public.benefit_coin_reclaims where benefit_application_id = (select id from public.benefit_applications where idempotency_key = 'review-liquor-benefit-1')), 0::bigint, 'applying a benefit never falsely marks physical coins reclaimed');
select throws_ok(
  format(
    'select * from public.complete_checkout(%L, %s, true, %L, %L)',
    '98100000-0000-4000-8000-000000000002',
    (select version from public.table_sessions where id = '98100000-0000-4000-8000-000000000002'),
    '00000000-0000-4000-8000-000000000002', 'review-liquor-payment-before-reclaim'
  ),
  '55000', 'physical coin reclaim confirmation is required', 'payment is blocked while actual physical reclaim is unconfirmed'
);
select results_eq(
  $$ select reclaimed_quantity from public.confirm_member_liquor_coin_reclaim(
    (select id from public.benefit_applications where idempotency_key = 'review-liquor-benefit-1'),
    '00000000-0000-4000-8000-000000000002', 'review-liquor-reclaim-1'
  ) $$,
  array[2], 'staff explicitly records the two coins actually reclaimed'
);
select is((select count(*) from public.coin_transactions where benefit_application_id = (select id from public.benefit_applications where idempotency_key = 'review-liquor-benefit-1') and transaction_type = 'CORRECTION'), 1::bigint, 'physical reclaim appends a linked correction ledger row');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id = '98100000-0000-4000-8000-000000000002'), 0, 'liquor service removes the allocated bottles from coin earnings');

select results_eq(
  $$ select revoked_benefits from public.reopen_checkout(
    '98100000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000003', '추가 주문 재개'
  ) $$,
  array[1], 'checkout reopen revokes the applied liquor coupon'
);
select results_eq(
  $$ select coin_delta from public.record_coin_issue(
    (select oi.id from public.order_items oi join public.orders o on o.id = oi.order_id where o.idempotency_key = 'review-liquor-order'),
    2::smallint, '00000000-0000-4000-8000-000000000003', 'review-liquor-issue-2'
  ) $$,
  array[2], 'reclaimed units can be issued again only after checkout is reopened'
);

do $$ begin
  perform * from public.begin_checkout('98100000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000003');
end $$;
select results_eq(
  $$ select coin_reclaim_warning from public.apply_member_liquor_service(
    '98100000-0000-4000-8000-000000000002', '00000000-0000-4000-8000-000000000003',
    'review-liquor-benefit-2'
  ) $$,
  array[2], 'reapplied liquor coupon again excludes newly reissued coins'
);
select is((select coin_reclaim_required_quantity from public.benefit_applications where idempotency_key = 'review-liquor-benefit-2'), 2::smallint, 'reapplied benefit preserves the new physical reclaim requirement');

reset role;
select * from finish();
rollback;
