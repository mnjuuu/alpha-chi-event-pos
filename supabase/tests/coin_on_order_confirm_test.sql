begin;
select plan(21);

-- Fixture: one general table and one meeting table with open sessions.
insert into public.physical_tables(id,code,label,zone,kind,capacity,x,y,width,height) values
  ('ec100000-0000-4000-8000-000000000001','X91','코인 정책 테스트','X','GENERAL',4,1,1,10,10),
  ('ec100000-0000-4000-8000-000000000002','X92','코인 정책 미팅','X','MEETING',8,1,1,10,10);
insert into public.table_sessions(id,physical_table_id,opened_by_staff_id) values
  ('ec200000-0000-4000-8000-000000000001','ec100000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001'),
  ('ec200000-0000-4000-8000-000000000002','ec100000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001');

set local role service_role;

-- 1. Order confirmation issues coins at once: set 3C, food 1C x2, soju 1C x2, cola 0C.
select results_eq(
  $$ select was_created from public.place_order('ec200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000023","quantity":1,"options":{"chickenFlavor":"BASIC"}},
      {"menu_item_id":"20000000-0000-4000-8000-000000000003","quantity":2},
      {"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2},
      {"menu_item_id":"20000000-0000-4000-8000-000000000031","quantity":1}]'::jsonb, null, 'coinpol-order-1') $$,
  array[true], 'first order is confirmed');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000001'), 7, 'set 3C + food 2C + soju 2C + cola 0C are issued at confirmation');
select is((select count(*) from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000001' and transaction_type='EARN'), 3::bigint, 'one EARN row per coin-earning line, none for 0C drinks');
select is((select delta from public.coin_transactions ct join public.order_items oi on oi.id=ct.order_item_id where oi.menu_item_id='20000000-0000-4000-8000-000000000023' and ct.table_session_id='ec200000-0000-4000-8000-000000000001'), 3::smallint, 'a set earns 3C per set');

-- 2. Replay of the same order key never issues twice.
select results_eq(
  $$ select was_created from public.place_order('ec200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000023","quantity":1,"options":{"chickenFlavor":"BASIC"}},
      {"menu_item_id":"20000000-0000-4000-8000-000000000003","quantity":2},
      {"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2},
      {"menu_item_id":"20000000-0000-4000-8000-000000000031","quantity":1}]'::jsonb, null, 'coinpol-order-1') $$,
  array[false], 'order replay is recognised');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000001'), 7, 'replay leaves the balance unchanged');

-- 3. A failed order issues nothing.
select throws_ok(
  $$ select * from public.place_order('ec200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000001","quantity":1}]'::jsonb, null, 'coinpol-order-fail') $$,
  '22023', 'inactive or unknown menu item', 'order with a hidden menu fails');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000001'), 7, 'failed order issues no coins');

-- 4. Additional orders earn the same way.
select lives_ok(
  $$ select * from public.place_order('ec200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000004","quantity":1}]'::jsonb, null, 'coinpol-order-2') $$,
  'additional order is confirmed');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000001'), 8, 'additional order adds 1C immediately');

-- 5. Serving issues nothing.
select lives_ok(
  $$ select * from public.record_fulfillment_with_coins(
    (select oi.id from public.order_items oi join public.orders o on o.id=oi.order_id where o.idempotency_key='coinpol-order-2'),
    null, 1::smallint, '00000000-0000-4000-8000-000000000001', 'coinpol-serve-1') $$,
  'serving the additional order is recorded');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000001'), 8, 'serving does not change the coin balance');

-- 6. Partial cancellation reclaims only the cancelled quantity, idempotently.
select lives_ok(
  $$ select * from public.cancel_order_items('ec200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',
    format('[{"orderItemId":"%s","quantity":1}]', (select oi.id from public.order_items oi join public.orders o on o.id=oi.order_id where o.idempotency_key='coinpol-order-1' and oi.menu_item_id='20000000-0000-4000-8000-000000000003'))::jsonb,
    'CUSTOMER_REQUEST', null, 'coinpol-cancel-part') $$,
  'one of two food items is cancelled even though coins were issued');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000001'), 7, 'partial cancel reclaims exactly 1C');
select lives_ok(
  $$ select * from public.cancel_order_items('ec200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',
    format('[{"orderItemId":"%s","quantity":1}]', (select oi.id from public.order_items oi join public.orders o on o.id=oi.order_id where o.idempotency_key='coinpol-order-1' and oi.menu_item_id='20000000-0000-4000-8000-000000000003'))::jsonb,
    'CUSTOMER_REQUEST', null, 'coinpol-cancel-part') $$,
  'partial cancel replay is accepted');
select is((select count(*) from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000001' and transaction_type='CORRECTION'), 1::bigint, 'partial cancel replay reclaims only once');

-- 7. Spent coins are still reclaimed on full cancel; the balance may go negative.
insert into public.coin_transactions(table_session_id, transaction_type, delta, reason, idempotency_key, created_by_staff_id)
values ('ec200000-0000-4000-8000-000000000001','ADJUST',-7,'테스트 사용','coinpol-spend-all','00000000-0000-4000-8000-000000000001');
select lives_ok(
  $$ select * from public.cancel_order((select id from public.orders where idempotency_key='coinpol-order-1'),'00000000-0000-4000-8000-000000000001','고객 요청 취소') $$,
  'unserved first order is fully cancelled');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000001'), -6, 'full cancel reclaims set 3C + remaining food 1C + soju 2C, going negative');
select is((select count(*) from public.coin_transactions ct join public.order_items oi on oi.id=ct.order_item_id join public.orders o on o.id=oi.order_id where o.idempotency_key='coinpol-order-1' and ct.transaction_type='CORRECTION' and ct.reason='주문 취소 코인 회수'), 4::bigint, 'every reclaim is an append-only correction row');

-- 8. Meeting tables never earn coins.
select lives_ok(
  $$ select * from public.place_order('ec200000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000003","quantity":1}]'::jsonb, null, 'coinpol-meeting-order') $$,
  'meeting order is confirmed');
select is((select count(*) from public.coin_transactions where table_session_id='ec200000-0000-4000-8000-000000000002'), 0::bigint, 'meeting orders issue no coins');

reset role;
select * from finish();
rollback;
