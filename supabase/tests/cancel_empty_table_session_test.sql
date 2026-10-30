begin;
select plan(15);

insert into public.physical_tables(id,code,label,zone,kind,capacity,x,y,width,height) values
  ('ec300000-0000-4000-8000-000000000001','X81','착석취소 일반','X','GENERAL',4,1,1,10,10),
  ('ec300000-0000-4000-8000-000000000002','X82','착석취소 주문','X','GENERAL',4,1,1,10,10),
  ('ec300000-0000-4000-8000-000000000003','X83','착석취소 미팅','X','MEETING',8,1,1,10,10);
insert into public.table_sessions(id,physical_table_id,opened_by_staff_id) values
  ('ec400000-0000-4000-8000-000000000001','ec300000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001'),
  ('ec400000-0000-4000-8000-000000000002','ec300000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001'),
  ('ec400000-0000-4000-8000-000000000003','ec300000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001');

set local role service_role;

-- 1. A seating with no orders is cancelled, kept as a CANCELLED row, and audited.
select results_eq($$ select was_cancelled from public.cancel_empty_table_session('ec400000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001') $$,
  array[true], 'empty seating is cancelled');
select is((select status::text from public.table_sessions where id='ec400000-0000-4000-8000-000000000001'), 'CANCELLED', 'session row is kept as CANCELLED');
select isnt((select closed_at from public.table_sessions where id='ec400000-0000-4000-8000-000000000001'), null, 'closed_at is recorded');
select is((select count(*) from public.audit_logs where action='TABLE_SEATING_CANCELLED' and entity_id='ec400000-0000-4000-8000-000000000001'), 1::bigint, 'cancellation is audited');
select results_eq($$ select was_cancelled from public.cancel_empty_table_session('ec400000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001') $$,
  array[false], 'repeat cancel is a no-op');
select lives_ok($$ insert into public.table_sessions(physical_table_id,opened_by_staff_id) values ('ec300000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001') $$,
  'the table can be seated again after cancellation');

-- 2. A seating with an active order cannot be cancelled.
select lives_ok($$ select * from public.place_order('ec400000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',
  '[{"menu_item_id":"20000000-0000-4000-8000-000000000003","quantity":1}]'::jsonb, null, 'seatcancel-order-1') $$, 'order placed');
select throws_ok($$ select * from public.cancel_empty_table_session('ec400000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001') $$,
  '55000', 'seating with active orders cannot be cancelled', 'active orders block seating cancellation');

-- 3. Checkout pending can be reverted to OPEN without paying, and then cancelling is blocked by the order.
select lives_ok($$ select * from public.begin_checkout('ec400000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001') $$, 'checkout started');
select throws_ok($$ select * from public.cancel_empty_table_session('ec400000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001') $$,
  '55000', 'table session is not open', 'checkout pending seating cannot be cancelled');
select lives_ok($$ select * from public.reopen_checkout('ec400000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001','결제 취소 (결제하지 않고 나감)') $$, 'leaving checkout reopens the session');
select is((select status::text from public.table_sessions where id='ec400000-0000-4000-8000-000000000002'), 'OPEN', 'session is back to OPEN');

-- 4. Once every order is cancelled (coins reclaimed to 0), the seating can be cancelled.
select lives_ok($$ select * from public.cancel_order((select id from public.orders where idempotency_key='seatcancel-order-1'),'00000000-0000-4000-8000-000000000001','잘못 주문') $$, 'order cancelled');
select results_eq($$ select was_cancelled from public.cancel_empty_table_session('ec400000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001') $$,
  array[true], 'seating with only cancelled orders and 0 coins can be cancelled');

-- 5. Meeting seatings are not cancelled here.
select throws_ok($$ select * from public.cancel_empty_table_session('ec400000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001') $$,
  '55000', 'only general table seating can be cancelled', 'meeting seating is rejected');

reset role;
select * from finish();
rollback;
