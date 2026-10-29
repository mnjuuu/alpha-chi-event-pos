begin;

select plan(28);

select is(
  (select count(*) from public.menu_items
   where category = 'SET' and coin_earn_per_unit = 3 and coin_redeem_cost is null),
  6::bigint,
  'all sets earn three coins and are not redemption rewards'
);
select is(
  (select count(*) from public.menu_items
   where category <> 'SET' and coin_redeem_cost is not null),
  7::bigint,
  'non-set redemption policy remains unchanged'
);
select ok(
  not has_function_privilege('anon', 'public.cancel_order_items(uuid,uuid,jsonb,text,text,text)', 'execute'),
  'anon cannot call item cancellation directly'
);
select ok(
  not has_function_privilege('authenticated', 'public.cancel_order_items(uuid,uuid,jsonb,text,text,text)', 'execute'),
  'authenticated clients cannot call item cancellation directly'
);
select ok(
  has_function_privilege('service_role', 'public.cancel_order_items(uuid,uuid,jsonb,text,text,text)', 'execute'),
  'service role can call item cancellation after server staff verification'
);
select is(
  (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relname in ('order_item_cancellation_batches', 'order_item_cancellations')
     and c.relrowsecurity),
  2::bigint,
  'both cancellation audit tables have RLS enabled'
);

insert into public.physical_tables(id, code, label, zone, kind, capacity, x, y, width, height)
values ('f1000000-0000-4000-8000-000000000001', 'X78', 'item cancellation test', 'X', 'GENERAL', 4, 1, 1, 10, 10);
insert into public.table_sessions(id, physical_table_id, opened_by_staff_id)
values ('f2000000-0000-4000-8000-000000000001', 'f1000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001');
insert into public.orders(id, table_session_id, idempotency_key, created_by_staff_id)
values
  ('f3000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000001', 'cancel-items-order-1', '00000000-0000-4000-8000-000000000001'),
  ('f3000000-0000-4000-8000-000000000002', 'f2000000-0000-4000-8000-000000000001', 'cancel-items-order-2', '00000000-0000-4000-8000-000000000001');
insert into public.order_items(
  id, order_id, menu_item_id, menu_name_snapshot, unit_price_snapshot,
  quantity, item_type, coin_earn_per_unit_snapshot
) values
  ('f4000000-0000-4000-8000-000000000001', 'f3000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'test food 1', 10000, 3, 'PAID', 1),
  ('f4000000-0000-4000-8000-000000000002', 'f3000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', 'test food 2', 9000, 2, 'PAID', 1),
  ('f4000000-0000-4000-8000-000000000003', 'f3000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000003', 'test benefit item', 8000, 1, 'PAID', 1),
  ('f4000000-0000-4000-8000-000000000004', 'f3000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000031', 'test reward', 0, 1, 'COIN_REWARD', 0);

set local role service_role;

select results_eq(
  $$ select cancelled_line_count, cancelled_total_quantity, was_created
     from public.cancel_order_items(
       'f2000000-0000-4000-8000-000000000001',
       '00000000-0000-4000-8000-000000000001',
       '[{"orderItemId":"f4000000-0000-4000-8000-000000000001","quantity":1},{"orderItemId":"f4000000-0000-4000-8000-000000000002","quantity":1}]',
       'DUPLICATE_ORDER', null, 'cancel-items-batch-1'
     ) $$,
  $$ values (2, 2, true) $$,
  'multiple selected menu quantities are cancelled atomically'
);
select is((select cancelled_quantity from public.order_items where id = 'f4000000-0000-4000-8000-000000000001'), 1::smallint, 'first item cancellation quantity is stored');
select is((select cancelled_quantity from public.order_items where id = 'f4000000-0000-4000-8000-000000000002'), 1::smallint, 'second item cancellation quantity is stored');
select is((select version from public.table_sessions where id = 'f2000000-0000-4000-8000-000000000001'), 2, 'session version increments once for a batch');
select is((select reason_code from public.order_item_cancellation_batches where idempotency_key = 'cancel-items-batch-1'), 'DUPLICATE_ORDER', 'required reason code is audited');
select is((select cancelled_by_staff_id from public.order_item_cancellation_batches where idempotency_key = 'cancel-items-batch-1'), '00000000-0000-4000-8000-000000000001'::uuid, 'cancelling staff is audited');

select results_eq(
  $$ select cancelled_line_count, cancelled_total_quantity, was_created
     from public.cancel_order_items(
       'f2000000-0000-4000-8000-000000000001',
       '00000000-0000-4000-8000-000000000001',
       '[{"orderItemId":"f4000000-0000-4000-8000-000000000002","quantity":1},{"orderItemId":"f4000000-0000-4000-8000-000000000001","quantity":1}]',
       'DUPLICATE_ORDER', null, 'cancel-items-batch-1'
     ) $$,
  $$ values (2, 2, false) $$,
  'same semantic request is idempotent even when item order changes'
);
select is((select count(*) from public.order_item_cancellation_batches where idempotency_key = 'cancel-items-batch-1'), 1::bigint, 'idempotent retry keeps one batch');
select is((select count(*) from public.order_item_cancellations c join public.order_item_cancellation_batches b on b.id = c.batch_id where b.idempotency_key = 'cancel-items-batch-1'), 2::bigint, 'idempotent retry keeps one line per item');

select throws_ok(
  $$ select * from public.cancel_order_items(
    'f2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"orderItemId":"f4000000-0000-4000-8000-000000000001","quantity":2}]',
    'DUPLICATE_ORDER', null, 'cancel-items-batch-1') $$,
  '23505', 'idempotency key belongs to another cancellation request', 'changed retry payload is rejected'
);
select throws_ok(
  $$ select * from public.cancel_order_items(
    'f2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"orderItemId":"f4000000-0000-4000-8000-000000000001","quantity":1}]',
    'OTHER', null, 'cancel-items-other-missing') $$,
  '22023', 'other cancellation reason detail is required', 'OTHER requires a written detail'
);
select results_eq(
  $$ select cancelled_total_quantity, was_created from public.cancel_order_items(
    'f2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"orderItemId":"f4000000-0000-4000-8000-000000000001","quantity":2}]',
    'OTHER', '수량 입력 실수', 'cancel-items-rest-1') $$,
  $$ values (2, true) $$,
  'remaining quantity can be fully cancelled with detail'
);
select is((select cancelled_quantity from public.order_items where id = 'f4000000-0000-4000-8000-000000000001'), 3::smallint, 'full item cancellation retains the original row and quantity');

insert into public.order_item_fulfillments(order_item_id, quantity, fulfilled_by_staff_id, idempotency_key)
values ('f4000000-0000-4000-8000-000000000002', 1, '00000000-0000-4000-8000-000000000001', 'cancel-items-fulfilled');
select throws_ok(
  $$ select * from public.cancel_order_items(
    'f2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"orderItemId":"f4000000-0000-4000-8000-000000000002","quantity":1}]',
    'CUSTOMER_REQUEST', null, 'cancel-items-fulfilled-1') $$,
  '55000', 'fulfilled item cancellation requires administrator correction', 'fulfilled item cancellation is blocked'
);

insert into public.benefit_applications(id, table_session_id, benefit_type, amount, applied_by_staff_id, idempotency_key)
values ('f5000000-0000-4000-8000-000000000001', 'f2000000-0000-4000-8000-000000000001', 'MEMBER_PERCENT', 1000, '00000000-0000-4000-8000-000000000001', 'cancel-items-benefit');
insert into public.benefit_allocations(benefit_application_id, order_item_id, amount)
values ('f5000000-0000-4000-8000-000000000001', 'f4000000-0000-4000-8000-000000000003', 1000);
select throws_ok(
  $$ select * from public.cancel_order_items(
    'f2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"orderItemId":"f4000000-0000-4000-8000-000000000003","quantity":1}]',
    'CUSTOMER_REQUEST', null, 'cancel-items-benefit-1') $$,
  '55000', 'item with active benefit requires benefit revocation first', 'active-benefit allocation is protected'
);
select throws_ok(
  $$ select * from public.cancel_order_items(
    'f2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"orderItemId":"f4000000-0000-4000-8000-000000000004","quantity":1}]',
    'ACCIDENTAL_ADD', null, 'cancel-items-reward-1') $$,
  '22023', 'cancellation item is not an unpaid paid-menu item in this session', 'coin reward cancellation is blocked for administrator correction'
);

select throws_ok(
  $$ select * from public.cancel_order_items(
    'f2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"orderItemId":"f4000000-0000-4000-8000-000000000003","quantity":1},{"orderItemId":"f4000000-0000-4000-8000-000000000002","quantity":1}]',
    'CUSTOMER_REQUEST', null, 'cancel-items-atomic-fail') $$,
  '55000', 'fulfilled item cancellation requires administrator correction', 'one invalid selected item aborts the entire batch'
);
select is((select cancelled_quantity from public.order_items where id = 'f4000000-0000-4000-8000-000000000003'), 0::smallint, 'atomic failure does not cancel another selected item');
select is((select count(*) from public.order_item_cancellation_batches where idempotency_key = 'cancel-items-atomic-fail'), 0::bigint, 'atomic failure leaves no audit batch');

update public.table_sessions set status = 'CHECKOUT_PENDING' where id = 'f2000000-0000-4000-8000-000000000001';
select throws_ok(
  $$ select * from public.cancel_order_items(
    'f2000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
    '[{"orderItemId":"f4000000-0000-4000-8000-000000000003","quantity":1}]',
    'SOLD_OUT', null, 'cancel-items-checkout-1') $$,
  '55000', 'table session is not open for cancellation', 'checkout-pending session blocks item cancellation'
);

reset role;
select set_config('request.jwt.claims', '{"sub":"f9000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}', true);
set local role authenticated;
select is((select count(*) from public.order_item_cancellation_batches), 0::bigint, 'unverified authenticated user cannot read cancellation batches');
select is((select count(*) from public.order_item_cancellations), 0::bigint, 'unverified authenticated user cannot read cancellation lines');

reset role;
select * from finish();
rollback;
