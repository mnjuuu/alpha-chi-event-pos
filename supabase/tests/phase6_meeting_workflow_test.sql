begin;
-- Fixture: these scenarios were written around FOOD-001/002, which are now
-- hidden from the lineup. Re-enable them inside this rolled-back test only.
update public.menu_items set is_active = true where sku in ('FOOD-001', 'FOOD-002');
select plan(43);

select ok(not has_function_privilege('anon', 'public.create_meeting_reservation(uuid,timestamptz,text,smallint,integer,boolean,jsonb,uuid,text)', 'execute'), 'anon cannot create meeting reservations');
select ok(not has_function_privilege('authenticated', 'public.create_meeting_reservation(uuid,timestamptz,text,smallint,integer,boolean,jsonb,uuid,text)', 'execute'), 'authenticated clients cannot create meeting reservations directly');
select ok(not has_function_privilege('authenticated', 'public.seat_meeting_reservation(uuid,uuid,text)', 'execute'), 'authenticated clients cannot seat reservations directly');
select ok(not has_function_privilege('authenticated', 'public.complete_meeting_checkout(uuid,integer,boolean,uuid,text)', 'execute'), 'authenticated clients cannot close meeting payments directly');
select ok(not has_table_privilege('anon', 'public.meeting_reservation_events', 'select'), 'anon cannot read meeting audit events');
select ok(not has_table_privilege('authenticated', 'public.meeting_reservation_events', 'insert'), 'authenticated clients cannot forge meeting audit events');

insert into public.physical_tables(id,code,label,zone,kind,capacity,x,y,width,height)
select '99600000-0000-4000-8000-000000000001', 'Z'||lpad(candidate::text,2,'0'),
  'phase6 isolated meeting table','Z','MEETING',8,1,1,10,10
from generate_series(0,99) candidate
where not exists (select 1 from public.physical_tables where code='Z'||lpad(candidate::text,2,'0'))
order by candidate
limit 1;

set local role service_role;

select throws_ok(
  $$ select * from public.create_meeting_reservation(
    '99600000-0000-4000-8000-000000000001', '2026-10-30 20:00:00+09', '잘못된 시간',
    4::smallint, 100000, true,
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000016","menu_role":"SOUP"},{"menu_item_id":"20000000-0000-4000-8000-000000000001","menu_role":"MAIN"},{"menu_item_id":"20000000-0000-4000-8000-000000000012","menu_role":"SIDE"}]'::jsonb,
    '00000000-0000-4000-8000-000000000001', 'phase6-invalid-slot'
  ) $$,
  '22023', 'meeting start must use an event time slot', 'only 19, 21, and 23 KST event slots are accepted'
);

select results_eq(
  $$ select was_created from public.create_meeting_reservation(
    '99600000-0000-4000-8000-000000000001', '2026-10-30 19:00:00+09', '테스트 19시팀',
    8::smallint, 160000, false,
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000016","menu_role":"SOUP"},{"menu_item_id":"20000000-0000-4000-8000-000000000001","menu_role":"MAIN"},{"menu_item_id":"20000000-0000-4000-8000-000000000012","menu_role":"SIDE"}]'::jsonb,
    '00000000-0000-4000-8000-000000000001', 'phase6-reservation-19'
  ) $$,
  array[true], '19:00 meeting reservation is created atomically with menus'
);
select results_eq(
  $$ select was_created from public.create_meeting_reservation(
    '99600000-0000-4000-8000-000000000001', '2026-10-30 19:00:00+09', '테스트 19시팀',
    8::smallint, 160000, false,
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000016","menu_role":"SOUP"},{"menu_item_id":"20000000-0000-4000-8000-000000000001","menu_role":"MAIN"},{"menu_item_id":"20000000-0000-4000-8000-000000000012","menu_role":"SIDE"}]'::jsonb,
    '00000000-0000-4000-8000-000000000001', 'phase6-reservation-19'
  ) $$,
  array[false], 'duplicate reservation request is idempotent'
);
select is((select status::text from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'), 'MENU_CONFIRMED', 'reservation starts with all three menus confirmed');
select is((select count(*) from public.meeting_reservation_items where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')), 3::bigint, 'reservation stores exactly three included menus');
select is((select count(distinct menu_role) from public.meeting_reservation_items where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')), 3::bigint, 'soup, main, and side roles are unique');
select is((select count(*) from public.meeting_reservation_events where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19') and event_type = 'CREATED'), 1::bigint, 'reservation creation audit is append-only and singular');
select throws_ok(
  $$ select * from public.create_meeting_reservation(
    '99600000-0000-4000-8000-000000000001', '2026-10-30 19:00:00+09', '중복 팀',
    4::smallint, 0, false,
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000016","menu_role":"SOUP"},{"menu_item_id":"20000000-0000-4000-8000-000000000001","menu_role":"MAIN"},{"menu_item_id":"20000000-0000-4000-8000-000000000012","menu_role":"SIDE"}]'::jsonb,
    '00000000-0000-4000-8000-000000000002', 'phase6-reservation-conflict'
  ) $$,
  '23505', 'meeting time slot is already reserved', 'same physical table and slot cannot be double-booked'
);

select results_eq(
  $$ select deposit_amount, deposit_confirmed, was_updated from public.update_meeting_deposit(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'),
    160000, true, '00000000-0000-4000-8000-000000000002', 'phase6-deposit-confirm'
  ) $$,
  $$ values (160000, true, true) $$,
  'staff can confirm the reservation total deposit'
);
select ok((select deposit_confirmed_at is not null from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'), 'deposit confirmation time is retained');
select results_eq(
  $$ select was_updated from public.update_meeting_deposit(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'),
    160000, true, '00000000-0000-4000-8000-000000000002', 'phase6-deposit-confirm'
  ) $$,
  array[false], 'duplicate deposit confirmation is idempotent'
);

select throws_ok(
  $$ select * from public.advance_meeting_reservation(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'),
    'SETUP_COMPLETE', '00000000-0000-4000-8000-000000000001', 'phase6-skip-kitchen'
  ) $$,
  '55000', 'meeting status transition is not allowed', 'preparation states cannot be skipped'
);
select results_eq(
  $$ select status::text from public.advance_meeting_reservation(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'),
    'KITCHEN_NOTIFIED', '00000000-0000-4000-8000-000000000001', 'phase6-kitchen-19'
  ) $$,
  array['KITCHEN_NOTIFIED'], 'kitchen notification is recorded'
);
select results_eq(
  $$ select status::text from public.advance_meeting_reservation(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'),
    'SETUP_COMPLETE', '00000000-0000-4000-8000-000000000003', 'phase6-setup-19'
  ) $$,
  array['SETUP_COMPLETE'], 'food setup completion is recorded'
);

select results_eq(
  $$ select was_created from public.create_meeting_reservation(
    '99600000-0000-4000-8000-000000000001', '2026-10-30 21:00:00+09', '테스트 21시팀',
    6::smallint, 120000, true,
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000014","menu_role":"SOUP"},{"menu_item_id":"20000000-0000-4000-8000-000000000003","menu_role":"MAIN"},{"menu_item_id":"20000000-0000-4000-8000-000000000018","menu_role":"SIDE"}]'::jsonb,
    '00000000-0000-4000-8000-000000000001', 'phase6-reservation-21'
  ) $$,
  array[true], 'next meeting team reservation is created for the same table'
);
do $$ begin
  perform * from public.advance_meeting_reservation(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-21'),
    'KITCHEN_NOTIFIED', '00000000-0000-4000-8000-000000000001', 'phase6-kitchen-21'
  );
  perform * from public.advance_meeting_reservation(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-21'),
    'SETUP_COMPLETE', '00000000-0000-4000-8000-000000000001', 'phase6-setup-21'
  );
end $$;

select results_eq(
  $$ select was_created from public.seat_meeting_reservation(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'),
    '00000000-0000-4000-8000-000000000001', 'phase6-seat-19'
  ) $$,
  array[true], 'prepared first team is seated and gets a table session'
);
select is((select status::text from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'), 'SEATED', 'first reservation becomes seated');
select is((select count(*) from public.order_items oi join public.orders o on o.id = oi.order_id join public.table_sessions ts on ts.id = o.table_session_id where ts.meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19') and oi.item_type = 'MEETING_INCLUDED'), 3::bigint, 'three included menu items are materialized once at seating');
select is((select sum(coin_earn_per_unit_snapshot)::integer from public.order_items oi join public.orders o on o.id = oi.order_id join public.table_sessions ts on ts.id = o.table_session_id where ts.meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')), 0, 'meeting included menus never earn coins');
select results_eq(
  $$ select was_created from public.seat_meeting_reservation(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'),
    '00000000-0000-4000-8000-000000000001', 'phase6-seat-19'
  ) $$,
  array[false], 'duplicate seating request does not duplicate included menus'
);
select throws_ok(
  $$ select * from public.seat_meeting_reservation(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-21'),
    '00000000-0000-4000-8000-000000000002', 'phase6-seat-21-too-early'
  ) $$,
  '55000', 'previous meeting reservation is not closed', 'next team cannot enter before previous team closes'
);
select throws_ok(
  format(
    'select * from public.cancel_order(%L,%L,%L)',
    (select o.id from public.orders o join public.table_sessions ts on ts.id = o.table_session_id where ts.meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19') and exists (select 1 from public.order_items oi where oi.order_id = o.id and oi.item_type = 'MEETING_INCLUDED')),
    '00000000-0000-4000-8000-000000000001', '기본 메뉴 취소 시도'
  ),
  '55000', 'meeting included order cannot be cancelled', 'included menu order cannot be cancelled through the shared cancellation RPC'
);

select results_eq(
  $$ select was_created from public.place_order(
    (select id from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')),
    '00000000-0000-4000-8000-000000000002',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2},{"menu_item_id":"20000000-0000-4000-8000-000000000001","quantity":1}]'::jsonb,
    '미팅 추가 주문', 'phase6-additional-order-19'
  ) $$,
  array[true], 'meeting team can place paid additional orders with the shared order flow'
);
select is((select sum(coin_earn_per_unit_snapshot)::integer from public.order_items where order_id = (select id from public.orders where idempotency_key = 'phase6-additional-order-19')), 0, 'all meeting additional orders have zero coin earning snapshot');
select throws_ok(
  $$ select * from public.record_coin_issue(
    (select id from public.order_items where order_id = (select id from public.orders where idempotency_key = 'phase6-additional-order-19') limit 1),
    1::smallint, '00000000-0000-4000-8000-000000000001', 'phase6-meeting-coin-block'
  ) $$,
  '55000', 'meeting sessions do not use coins', 'meeting session coin issue remains blocked'
);

select results_eq(
  $$ select was_started from public.begin_meeting_checkout(
    (select id from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')),
    '00000000-0000-4000-8000-000000000001'
  ) $$,
  array[true], 'meeting additional-order checkout locks the session'
);
select throws_ok(
  format(
    'select * from public.complete_meeting_checkout(%L,%s,false,%L,%L)',
    (select id from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')),
    (select version from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')),
    '00000000-0000-4000-8000-000000000001', 'phase6-payment-unconfirmed-19'
  ),
  '22023', 'bank transfer confirmation is required', 'paid meeting additions require explicit transfer confirmation'
);
select results_eq(
  format(
    'select gross_amount,collected_amount,settlement_status from public.complete_meeting_checkout(%L,%s,true,%L,%L)',
    (select id from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')),
    (select version from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')),
    '00000000-0000-4000-8000-000000000001', 'phase6-payment-19'
  ),
  $$ values (21900,21900,'PROVISIONAL') $$,
  'only paid additional orders are collected while settlement stays provisional'
);
select is((select settlement_policy_snapshot ->> 'meeting_deposit_amount' from public.payments where idempotency_key = 'phase6-payment-19'), '160000', 'deposit is snapshotted separately from field collection');
select is((select settlement_policy_snapshot ->> 'meeting_settlement' from public.payments where idempotency_key = 'phase6-payment-19'), 'UNCONFIRMED', 'meeting owner settlement is not invented');
select is((select owner_share_amount from public.payments where idempotency_key = 'phase6-payment-19'), 0, 'unconfirmed meeting owner share is not presented as finalized money');
select is((select status::text from public.meeting_reservations where idempotency_key = 'phase6-reservation-19'), 'CLOSED', 'payment atomically closes the reservation');
select is((select status::text from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-19')), 'CLOSED', 'payment atomically closes the meeting table session');

select results_eq(
  $$ select was_created from public.seat_meeting_reservation(
    (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-21'),
    '00000000-0000-4000-8000-000000000002', 'phase6-seat-21'
  ) $$,
  array[true], 'next team can enter after the previous reservation is closed'
);
select results_eq(
  $$ select was_started from public.begin_meeting_checkout(
    (select id from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-21')),
    '00000000-0000-4000-8000-000000000002'
  ) $$,
  array[true], 'meeting session without additions can still begin turnover checkout'
);
select results_eq(
  format(
    'select gross_amount,collected_amount from public.complete_meeting_checkout(%L,%s,false,%L,%L)',
    (select id from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-21')),
    (select version from public.table_sessions where meeting_reservation_id = (select id from public.meeting_reservations where idempotency_key = 'phase6-reservation-21')),
    '00000000-0000-4000-8000-000000000002', 'phase6-payment-21-zero'
  ),
  $$ values (0,0) $$,
  'zero-addition team can close without a bank transfer requirement'
);
select is((select count(*) from public.payments where table_session_id in (select id from public.table_sessions where meeting_reservation_id in (select id from public.meeting_reservations where idempotency_key in ('phase6-reservation-19','phase6-reservation-21')))), 2::bigint, 'each reservation session receives exactly one closure payment record');

reset role;
select * from finish();
rollback;
