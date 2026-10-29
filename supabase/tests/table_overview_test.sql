begin;
select plan(9);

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

insert into public.table_sessions(id, physical_table_id, opened_by_staff_id)
values
  (
    '95000000-0000-4000-8000-000000000001',
    '10000000-0000-4000-8000-000000000001',
    '00000000-0000-4000-8000-000000000001'
  ),
  (
    '95000000-0000-4000-8000-000000000002',
    '10000000-0000-4000-8000-000000000002',
    '00000000-0000-4000-8000-000000000001'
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

select is((select count(*) from public.table_overview), 21::bigint, 'verified staff sees 21 table summaries');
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
  (select display_status from public.table_overview where code = 'D02'),
  'CHECKOUT_PENDING'::text,
  'checkout-pending sessions have precedence in the summary'
);
select is(
  (select display_status from public.table_overview where code = 'M02'),
  'RESERVED'::text,
  'the next active meeting reservation is shown as reserved'
);

reset role;
select * from finish();
rollback;
