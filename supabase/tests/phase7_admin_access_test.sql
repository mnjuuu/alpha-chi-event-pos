begin;
select plan(20);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_anonymous
)
values
  (
    '97000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', null, '', now(),
    '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true
  ),
  (
    '97000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', null, '', now(),
    '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true
  ),
  (
    '97000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated',
    'no-profile@example.invalid', '', now(),
    '{"provider":"email","providers":["email"]}', '{}', now(), now(), false
  ),
  (
    '97000000-0000-4000-8000-000000000004', 'authenticated', 'authenticated',
    'inactive-admin@example.invalid', '', now(),
    '{"provider":"email","providers":["email"]}', '{}', now(), now(), false
  ),
  (
    '97000000-0000-4000-8000-000000000005', 'authenticated', 'authenticated',
    'mfa-admin@example.invalid', '', now(),
    '{"provider":"email","providers":["email"]}', '{}', now(), now(), false
  ),
  (
    '97000000-0000-4000-8000-000000000006', 'authenticated', 'authenticated',
    'admin@example.invalid', '', now(),
    '{"provider":"email","providers":["email"]}', '{}', now(), now(), false
  );

insert into public.staff_sessions(auth_user_id, staff_id, expires_at)
values (
  '97000000-0000-4000-8000-000000000002',
  '00000000-0000-4000-8000-000000000001',
  now() + interval '8 hours'
);

insert into public.admin_profiles(auth_user_id, email, is_active, mfa_required)
values
  (
    '97000000-0000-4000-8000-000000000004',
    'inactive-admin@example.invalid', false, false
  ),
  (
    '97000000-0000-4000-8000-000000000005',
    'mfa-admin@example.invalid', true, true
  ),
  (
    '97000000-0000-4000-8000-000000000006',
    'admin@example.invalid', true, false
  );

insert into public.expenses(id, description, amount, incurred_at, created_by_auth_user_id)
values (
  '97000000-0000-4000-8000-000000000007',
  'phase7 access test', 1000, now(), '97000000-0000-4000-8000-000000000006'
);

insert into public.audit_logs(actor_auth_user_id, action, entity_type, entity_id, after_data)
values (
  '97000000-0000-4000-8000-000000000006',
  'PHASE7_ACCESS_TEST', 'expense',
  '97000000-0000-4000-8000-000000000007', '{"test":true}'
);

select ok(
  has_table_privilege('authenticated', 'public.expenses', 'select'),
  'authenticated users have SELECT privilege before RLS filtering'
);
select ok(
  has_table_privilege('authenticated', 'public.audit_logs', 'select'),
  'authenticated users have audit SELECT privilege before RLS filtering'
);
select ok(
  not has_table_privilege('anon', 'public.expenses', 'select'),
  'anon role has no expense SELECT privilege'
);

set local role authenticated;
select set_config(
  'request.jwt.claims',
  '{"sub":"97000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}',
  true
);
select is((select count(*) from public.expenses), 0::bigint, 'unverified anonymous user cannot read expenses');
select is((select count(*) from public.audit_logs), 0::bigint, 'unverified anonymous user cannot read audit logs');

select set_config(
  'request.jwt.claims',
  '{"sub":"97000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":true}',
  true
);
select is((select count(*) from public.expenses), 0::bigint, 'verified staff cannot read expenses');
select is((select count(*) from public.audit_logs), 0::bigint, 'verified staff cannot read audit logs');

select set_config(
  'request.jwt.claims',
  '{"sub":"97000000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1","is_anonymous":false}',
  true
);
select is((select count(*) from public.expenses), 0::bigint, 'user without admin profile cannot read expenses');
select is((select count(*) from public.audit_logs), 0::bigint, 'user without admin profile cannot read audit logs');

select set_config(
  'request.jwt.claims',
  '{"sub":"97000000-0000-4000-8000-000000000004","role":"authenticated","aal":"aal2","is_anonymous":false}',
  true
);
select is((select count(*) from public.expenses), 0::bigint, 'inactive admin cannot read expenses');
select is((select count(*) from public.audit_logs), 0::bigint, 'inactive admin cannot read audit logs');

select set_config(
  'request.jwt.claims',
  '{"sub":"97000000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal1","is_anonymous":false}',
  true
);
select is((select private.is_admin()), false, 'MFA-required admin is not authorized at AAL1');
select is((select count(*) from public.expenses), 0::bigint, 'MFA-required AAL1 admin cannot read expenses');
select is((select count(*) from public.audit_logs), 0::bigint, 'MFA-required AAL1 admin cannot read audit logs');

select set_config(
  'request.jwt.claims',
  '{"sub":"97000000-0000-4000-8000-000000000005","role":"authenticated","aal":"aal2","is_anonymous":false}',
  true
);
select is((select private.is_admin()), true, 'MFA-required admin is authorized at AAL2');
select is((select count(*) from public.expenses), 1::bigint, 'MFA-required AAL2 admin can read expenses');
select is((select count(*) from public.audit_logs), 1::bigint, 'MFA-required AAL2 admin can read audit logs');

select set_config(
  'request.jwt.claims',
  '{"sub":"97000000-0000-4000-8000-000000000006","role":"authenticated","aal":"aal1","is_anonymous":false}',
  true
);
select is((select private.is_admin()), true, 'active admin without MFA requirement is authorized at AAL1');
select is((select count(*) from public.expenses), 1::bigint, 'active admin can read expenses');
select is((select count(*) from public.audit_logs), 1::bigint, 'active admin can read audit logs');

reset role;
select * from finish();
rollback;
