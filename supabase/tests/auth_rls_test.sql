begin;
select plan(15);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_anonymous
)
values
  (
    '90000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', null, '', now(),
    '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true
  ),
  (
    '90000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', null, '', now(),
    '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true
  ),
  (
    '90000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'admin-test@example.invalid', '', now(),
    '{"provider":"email","providers":["email"]}', '{}', now(), now(), false
  );

insert into public.staff_sessions(auth_user_id, staff_id, expires_at)
values (
  '90000000-0000-4000-8000-000000000002',
  '00000000-0000-4000-8000-000000000001',
  now() + interval '8 hours'
);

insert into public.admin_profiles(auth_user_id, email, is_active, mfa_required)
values ('90000000-0000-4000-8000-000000000003', 'admin-test@example.invalid', true, false);

insert into public.table_sessions(id, physical_table_id, opened_by_staff_id)
values (
  '91000000-0000-4000-8000-000000000001',
  '10000000-0000-4000-8000-000000000001',
  '00000000-0000-4000-8000-000000000001'
);

insert into public.orders(id, table_session_id, idempotency_key, created_by_staff_id)
values (
  '92000000-0000-4000-8000-000000000001',
  '91000000-0000-4000-8000-000000000001',
  'rls-order-test-0001',
  '00000000-0000-4000-8000-000000000001'
);

insert into public.payments(
  id, table_session_id, gross_amount, collected_amount,
  settlement_base_amount, owner_share_amount, settlement_policy_snapshot,
  idempotency_key, completed_by_staff_id, transfer_confirmed
)
values (
  '93000000-0000-4000-8000-000000000001',
  '91000000-0000-4000-8000-000000000001',
  10000, 10000, 10000, 5000, '{"test":true}',
  'rls-payment-test-0001',
  '00000000-0000-4000-8000-000000000001', true
);

insert into public.benefit_applications(
  id, table_session_id, benefit_type, amount, applied_by_staff_id,
  idempotency_key, coin_reclaim_required_quantity
)
values (
  '94000000-0000-4000-8000-000000000001',
  '91000000-0000-4000-8000-000000000001',
  'MEMBER_DRINK_SERVICE', 10000,
  '00000000-0000-4000-8000-000000000001',
  'rls-benefit-test-0001', 1
);

insert into public.benefit_coin_reclaims(
  benefit_application_id, quantity, confirmed_by_staff_id, idempotency_key
)
values (
  '94000000-0000-4000-8000-000000000001', 1,
  '00000000-0000-4000-8000-000000000001', 'rls-reclaim-test-0001'
);

set local role authenticated;
select set_config(
  'request.jwt.claims',
  '{"sub":"90000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}',
  true
);

select is((select count(*) from public.staff), 0::bigint, 'unverified anonymous user cannot read staff');
select is((select count(*) from public.menu_items), 0::bigint, 'unverified anonymous user cannot read menu data');
select is((select count(*) from public.orders), 0::bigint, 'unverified anonymous user cannot read orders');
select is((select count(*) from public.payments), 0::bigint, 'unverified anonymous user cannot read payments');
select is((select count(*) from public.benefit_coin_reclaims), 0::bigint, 'unverified anonymous user cannot read physical coin reclaim audit');

select set_config(
  'request.jwt.claims',
  '{"sub":"90000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":true}',
  true
);

select is((select count(*) from public.staff), 1::bigint, 'verified staff can read only their own profile');
select is((select count(*) from public.staff_sessions), 1::bigint, 'verified staff can read only their own session');
select is((select count(*) from public.menu_items), 33::bigint, 'verified staff can read menu data');
select is((select count(*) from public.orders where id = '92000000-0000-4000-8000-000000000001'), 1::bigint, 'verified staff can read operational orders');
select is((select count(*) from public.payments where id = '93000000-0000-4000-8000-000000000001'), 1::bigint, 'verified staff can read operational payments');
select is((select count(*) from public.benefit_coin_reclaims), 1::bigint, 'verified staff can read physical coin reclaim audit');
select is((select count(*) from public.admin_profiles), 0::bigint, 'verified staff cannot read admin profiles');

select set_config(
  'request.jwt.claims',
  '{"sub":"90000000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1","is_anonymous":false}',
  true
);

select is((select count(*) from public.staff), 27::bigint, 'authorized admin can read staff profiles');
select is((select count(*) from public.orders where id = '92000000-0000-4000-8000-000000000001'), 1::bigint, 'authorized admin can read orders');
select is((select count(*) from public.payments where id = '93000000-0000-4000-8000-000000000001'), 1::bigint, 'authorized admin can read payments');

reset role;
select * from finish();
rollback;
