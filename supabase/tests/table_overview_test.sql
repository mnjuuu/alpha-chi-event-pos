begin;
select plan(16);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_anonymous
)
values
  (
    '94000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', null, '', now(),
    '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true
  ),
  (
    '94000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', null, '', now(),
    '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true
  );

insert into public.staff_sessions(auth_user_id, staff_id, expires_at)
values (
  '94000000-0000-4000-8000-000000000002',
  '00000000-0000-4000-8000-000000000001',
  now() + interval '8 hours'
);

insert into public.table_sessions(id, physical_table_id, status, opened_at, closed_at, opened_by_staff_id, closed_by_staff_id)
values
  (
    '95000000-0000-4000-8000-000000000000',
    '10000000-0000-4000-8000-000000000001',
    'CLOSED', now() - interval '2 hours', now() - interval '1 hour',
    '00000000-0000-4000-8000-000000000001',
    '00000000-0000-4000-8000-000000000001'
  ),
  (
    '95000000-0000-4000-8000-000000000009',
    '10000000-0000-4000-8000-000000000001',
    'CANCELLED', now() - interval '90 minutes', now() - interval '80 minutes',
    '00000000-0000-4000-8000-000000000001',
    '00000000-0000-4000-8000-000000000001'
  ),
  (
    '95000000-0000-4000-8000-000000000001',
    '10000000-0000-4000-8000-000000000001',
    'OPEN', now(), null,
    '00000000-0000-4000-8000-000000000001', null
  ),
  (
    '95000000-0000-4000-8000-000000000002',
    '10000000-0000-4000-8000-000000000002',
    'OPEN', now(), null,
    '00000000-0000-4000-8000-000000000001', null
  );

update public.table_sessions
set status = 'CHECKOUT_PENDING'
where id = '95000000-0000-4000-8000-000000000002';

insert into public.meeting_reservations(
  physical_table_id, starts_at, guest_display_name, party_size, status
)
values (
  '10000000-0000-4000-8000-000000000005',
  now() + interval '1 hour',
  '테스트 예약', 6, 'CONFIRMED'
);

insert into public.orders(id, table_session_id, idempotency_key, created_by_staff_id)
values (
  '96000000-0000-4000-8000-000000000001',
  '95000000-0000-4000-8000-000000000001',
  'phase3-overview-order',
  '00000000-0000-4000-8000-000000000001'
);

insert into public.order_items(
  order_id, menu_item_id, menu_name_snapshot, unit_price_snapshot, quantity, item_type
)
values (
  '96000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000029',
  '소주', 5000, 2, 'PAID'
);

insert into public.coin_transactions(
  table_session_id, transaction_type, delta, reason, idempotency_key, created_by_staff_id
) values (
  '95000000-0000-4000-8000-000000000001', 'ADJUST', 7, '배치도 코인 표시 검증',
  'phase3-overview-coins', '00000000-0000-4000-8000-000000000001'
);

select ok(
  (select reloptions @> array['security_invoker=true'] from pg_class where oid = 'public.table_overview'::regclass),
  'table overview view uses caller RLS'
);
select ok(
  has_table_privilege('authenticated', 'public.table_overview', 'select'),
  'authenticated users can select the overview view'
);
select ok(
  not has_table_privilege('authenticated', 'public.table_sessions', 'insert'),
  'authenticated clients cannot create sessions directly'
);

set local role authenticated;
select set_config(
  'request.jwt.claims',
  '{"sub":"94000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}',
  true
);

select is((select count(*) from public.table_overview), 0::bigint, 'unverified anonymous user sees no table overview');

select set_config(
  'request.jwt.claims',
  '{"sub":"94000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":true}',
  true
);

select is((select count(*) from public.table_overview), 23::bigint, 'verified staff sees 23 table summaries');
select is(
  (select display_status from public.table_overview where code = 'D01'),
  'OCCUPIED'::text,
  'an open session is shown as occupied'
);
select is(
  (select unpaid_amount from public.table_overview where code = 'D01'),
  10000,
  'overview calculates only the table unpaid summary'
);
select is(
  (select coin_balance from public.table_overview where code = 'D01'),
  7,
  'overview returns the active session coin ledger balance'
);
select is(
  (select session_round from public.table_overview where code = 'D01'),
  2,
  'round counts started non-cancelled table sessions and excludes cancelled sessions'
);
select is(
  (select fulfillment_status from public.table_service_overview where physical_table_id = '10000000-0000-4000-8000-000000000001'),
  'PENDING'::text,
  'an ordered but unfulfilled table is shown as pending'
);
select is(
  (select fulfillment_status from public.table_service_overview where physical_table_id = '10000000-0000-4000-8000-000000000003'),
  'EMPTY'::text,
  'a table without an active session is shown as empty'
);
select ok(
  has_table_privilege('authenticated', 'public.table_service_overview', 'select'),
  'verified operators can query the service status view'
);
select is(
  (select display_status from public.table_overview where code = 'D02'),
  'CHECKOUT_PENDING'::text,
  'checkout-pending sessions have precedence in the summary'
);
select is(
  (select display_status from public.table_overview where code = 'M02'),
  'RESERVED'::text,
  'the next active meeting reservation is shown as reserved'
);
select is(
  (select coin_balance from public.table_overview where code = 'D03'),
  0,
  'an empty table has a zero coin balance'
);
select is(
  (select session_round from public.table_overview where code = 'D03'),
  null,
  'an empty table has no active session round'
);

reset role;
select * from finish();
rollback;
