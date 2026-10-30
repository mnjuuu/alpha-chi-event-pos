begin;
select plan(28);

insert into public.physical_tables(id,code,label,zone,kind,capacity,x,y,width,height) values
  ('ec500000-0000-4000-8000-000000000001','X71','잭팟A','X','GENERAL',4,1,1,10,10),
  ('ec500000-0000-4000-8000-000000000002','X72','잭팟B','X','GENERAL',4,1,1,10,10),
  ('ec500000-0000-4000-8000-000000000003','X73','잭팟C','X','GENERAL',4,1,1,10,10),
  ('ec500000-0000-4000-8000-000000000004','X74','결제취소D','X','GENERAL',4,1,1,10,10);
insert into public.table_sessions(id,physical_table_id,opened_by_staff_id) values
  ('ec600000-0000-4000-8000-000000000001','ec500000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001'),
  ('ec600000-0000-4000-8000-000000000002','ec500000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001'),
  ('ec600000-0000-4000-8000-000000000003','ec500000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001'),
  ('ec600000-0000-4000-8000-000000000004','ec500000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001');

set local role service_role;

-- A: soju x2 + beer x1 + draft beer x1 + food x1.
select lives_ok($$ select * from public.place_order('ec600000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',
  '[{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2},{"menu_item_id":"20000000-0000-4000-8000-000000000030","quantity":1},
    {"menu_item_id":"20000000-0000-4000-8000-000000000037","quantity":1},{"menu_item_id":"20000000-0000-4000-8000-000000000003","quantity":1}]'::jsonb, null, 'jackpot-a-order') $$, 'A order');
select throws_ok($$ select * from public.apply_jackpot_777('ec600000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','jackpot-a-early') $$,
  '55000', 'benefit requires checkout pending', 'jackpot needs checkout pending');
select lives_ok($$ select * from public.begin_checkout('ec600000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001') $$, 'A checkout');
select results_eq($$ select amount, was_applied from public.apply_jackpot_777('ec600000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','jackpot-a-1') $$,
  $$ values (15000, true) $$, 'jackpot takes off soju x2 + bottled beer x1 = 15,000 (draft beer excluded)');
select results_eq($$ select amount, was_applied from public.apply_jackpot_777('ec600000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','jackpot-a-1') $$,
  $$ values (15000, false) $$, 'jackpot replay is idempotent');
select throws_ok($$ select * from public.apply_jackpot_777('ec600000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','jackpot-a-2') $$,
  '23505', 'jackpot already applied', 'jackpot applies once');
select results_eq($$ select amount from public.apply_member_percent_discount('ec600000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','jackpot-a-pct') $$,
  $$ select ((5900 + (select price from public.menu_items where id='20000000-0000-4000-8000-000000000003')) * 10 / 100)::integer $$,
  'member 10% is taken from what is left after the jackpot');
select lives_ok($$ select * from public.complete_checkout('ec600000-0000-4000-8000-000000000001',
  (select version from public.table_sessions where id='ec600000-0000-4000-8000-000000000001'), true,'00000000-0000-4000-8000-000000000001','jackpot-a-pay') $$, 'A pays');
select is((select jackpot_discount_amount from public.payments where idempotency_key='jackpot-a-pay'), 15000, 'payment records the jackpot discount');
select is((select collected_amount from public.payments where idempotency_key='jackpot-a-pay'),
  (select gross_amount - 15000 - member_discount_amount from public.payments where idempotency_key='jackpot-a-pay'), 'collected = gross - jackpot - 10%');
select is((select gross_amount from public.payments where idempotency_key='jackpot-a-pay'),
  15000 + 5900 + (select price from public.menu_items where id='20000000-0000-4000-8000-000000000003'), 'gross keeps the full order amount');

-- B: jackpot blocks the 2-bottle member liquor service.
select lives_ok($$ select * from public.place_order('ec600000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',
  '[{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2}]'::jsonb, null, 'jackpot-b-order') $$, 'B order');
select lives_ok($$ select * from public.begin_checkout('ec600000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001') $$, 'B checkout');
select lives_ok($$ select * from public.apply_jackpot_777('ec600000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001','jackpot-b-1') $$, 'B jackpot');
select throws_ok($$ select * from public.apply_member_liquor_service('ec600000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001','jackpot-b-liquor') $$,
  '55000', null, 'liquor service is blocked after a jackpot');

-- C: 10% first, then jackpot recalculates the 10%.
select lives_ok($$ select * from public.place_order('ec600000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001',
  '[{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":1},{"menu_item_id":"20000000-0000-4000-8000-000000000003","quantity":1}]'::jsonb, null, 'jackpot-c-order') $$, 'C order');
select lives_ok($$ select * from public.begin_checkout('ec600000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001') $$, 'C checkout');
select lives_ok($$ select * from public.apply_member_percent_discount('ec600000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001','jackpot-c-pct') $$, 'C 10% first');
select lives_ok($$ select * from public.apply_jackpot_777('ec600000-0000-4000-8000-000000000003','00000000-0000-4000-8000-000000000001','jackpot-c-1') $$, 'C jackpot after 10%');
select is((select amount from public.benefit_applications where table_session_id='ec600000-0000-4000-8000-000000000003' and benefit_type='MEMBER_PERCENT' and revoked_at is null),
  ((select price from public.menu_items where id='20000000-0000-4000-8000-000000000003') * 10 / 100)::integer, 'earlier 10% is recalculated without the soju');

-- D: cancelling menu lines from the checkout screen.
select lives_ok($$ select * from public.place_order('ec600000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001',
  '[{"menu_item_id":"20000000-0000-4000-8000-000000000003","quantity":2},{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":1}]'::jsonb, null, 'ckcancel-order') $$, 'D order');
select lives_ok($$ select * from public.begin_checkout('ec600000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001') $$, 'D checkout');
select lives_ok($$ select * from public.apply_member_percent_discount('ec600000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001','ckcancel-pct') $$, 'D 10%');
select results_eq($$ select revoked_benefits, session_status, was_created from public.cancel_items_in_checkout('ec600000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001',
  format('[{"orderItemId":"%s","quantity":1}]', (select oi.id from public.order_items oi join public.orders o on o.id=oi.order_id where o.idempotency_key='ckcancel-order' and oi.menu_item_id='20000000-0000-4000-8000-000000000003'))::jsonb,
  'CUSTOMER_REQUEST', null, 'ckcancel-1') $$,
  $$ values (1, 'CHECKOUT_PENDING'::text, true) $$, 'one food is cancelled at checkout, the 10% is released, the table stays in checkout');

select is((select sum(delta)::integer from public.coin_transactions where table_session_id='ec600000-0000-4000-8000-000000000004'),
  (select coin_earn_per_unit from public.menu_items where id='20000000-0000-4000-8000-000000000003') + 1, 'coins for the cancelled food are reclaimed');
select results_eq($$ select was_created from public.cancel_items_in_checkout('ec600000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001',
  '[]'::jsonb, 'CUSTOMER_REQUEST', null, 'ckcancel-1') $$, array[false], 'replay of the same checkout cancel does nothing');
select results_eq($$ select session_status from public.cancel_items_in_checkout('ec600000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000001',
  (select jsonb_agg(jsonb_build_object('orderItemId', oi.id, 'quantity', oi.quantity - oi.cancelled_quantity)) from public.order_items oi join public.orders o on o.id=oi.order_id where o.idempotency_key='ckcancel-order'),
  'CUSTOMER_REQUEST', null, 'ckcancel-2') $$, array['OPEN'::text], 'cancelling everything leaves the table open, not in checkout');
select is((select count(*) from public.payments where table_session_id='ec600000-0000-4000-8000-000000000004'), 0::bigint, 'no payment is created by checkout cancellation');

reset role;
select * from finish();
rollback;
