begin;
select plan(27);

-- Accounts: one staff (anonymous auth) and one admin.
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,is_anonymous) values
('9a000000-0000-4000-8000-000000000001','authenticated','authenticated',null,'',now(),'{"provider":"anonymous","providers":["anonymous"]}','{}',now(),now(),true),
('9a000000-0000-4000-8000-000000000002','authenticated','authenticated','reset-admin@example.invalid','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),false);
insert into public.staff_sessions(auth_user_id,staff_id,expires_at) values('9a000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()+interval '8 hours');
insert into public.admin_profiles(auth_user_id,email,is_active,mfa_required) values('9a000000-0000-4000-8000-000000000002','reset-admin@example.invalid',true,false);

-- Store settings fixture that must survive (a test table and an expense).
insert into public.physical_tables(id,code,label,zone,kind,capacity,x,y,width,height) values
('9a100000-0000-4000-8000-000000000001','Y71','초기화 테스트 1','Y','GENERAL',4,1,1,10,10),
('9a100000-0000-4000-8000-000000000002','Y72','초기화 테스트 2','Y','GENERAL',4,12,1,10,10),
('9a100000-0000-4000-8000-000000000003','Y73','초기화 미팅','Y','MEETING',8,23,1,10,10);
insert into public.expenses(description, amount, incurred_at, created_by_auth_user_id)
values ('초기화 보존 확인용 비용', 1000, now(), '9a000000-0000-4000-8000-000000000002');

-- Beta test data through the real workflow: paid table, open table, meeting reservation.
insert into public.table_sessions(id,physical_table_id,opened_by_staff_id) values
('9a200000-0000-4000-8000-000000000001','9a100000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001'),
('9a200000-0000-4000-8000-000000000002','9a100000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001');
insert into public.meeting_reservations(id,physical_table_id,starts_at,guest_display_name,party_size,deposit_amount,deposit_confirmed,status,created_by_staff_id,updated_by_staff_id,idempotency_key)
values('9a300000-0000-4000-8000-000000000001','9a100000-0000-4000-8000-000000000003',now()+interval '2 hours','초기화 예약',4,0,false,'CONFIRMED','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','reset-meeting-reservation');

set local role service_role;
do $$ declare v_item uuid; v_benefit uuid; v_version integer; begin
  perform * from public.place_order('9a200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000003","quantity":2},{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2}]'::jsonb, null, 'reset-order-paid');
  select oi.id into v_item from public.order_items oi join public.orders o on o.id=oi.order_id
  where o.idempotency_key='reset-order-paid' and oi.menu_item_id='20000000-0000-4000-8000-000000000003';
  perform * from public.record_order_item_fulfillment(v_item, null, 1::smallint, '00000000-0000-4000-8000-000000000001', 'reset-fulfill-1');
  perform * from public.cancel_order_items('9a200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',
    format('[{"orderItemId":"%s","quantity":1}]', v_item)::jsonb, 'CUSTOMER_REQUEST', null, 'reset-cancel-1');
  perform * from public.redeem_coins('9a200000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000031',1::smallint,'00000000-0000-4000-8000-000000000001','reset-redeem-1');
  perform * from public.begin_checkout('9a200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001');
  select benefit_application_id into v_benefit from public.apply_member_liquor_service('9a200000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','reset-benefit-1');
  perform * from public.confirm_member_liquor_coin_reclaim(v_benefit,'00000000-0000-4000-8000-000000000001','reset-reclaim-1');
  select version into v_version from public.table_sessions where id='9a200000-0000-4000-8000-000000000001';
  perform * from public.complete_checkout('9a200000-0000-4000-8000-000000000001', v_version, true, '00000000-0000-4000-8000-000000000001', 'reset-payment-1');
  perform * from public.place_order('9a200000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000001',
    '[{"menu_item_id":"20000000-0000-4000-8000-000000000004","quantity":1}]'::jsonb, null, 'reset-order-open');
end $$;
reset role;

select ok((select count(*) from public.payments where idempotency_key='reset-payment-1') = 1
  and (select count(*) from public.benefit_coin_reclaims) > 0
  and (select count(*) from public.order_item_cancellations) > 0
  and (select count(*) from public.order_item_fulfillments) > 0
  and (select count(*) from public.coin_transactions where transaction_type='REDEEM') > 0,
  'fixture covers payments, benefits, reclaims, cancellations, fulfillments and coin use');

-- Fingerprints of everything that must survive.
create temp table keep_before as
select 'menu_items' t, md5(coalesce(string_agg(x::text, '|' order by x::text), '')) h from public.menu_items x
union all select 'menu_set_components', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.menu_set_components x
union all select 'physical_tables', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.physical_tables x
union all select 'staff', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.staff x
union all select 'app_settings', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.app_settings x
union all select 'admin_profiles', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.admin_profiles x
union all select 'expenses', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.expenses x
union all select 'staff_sessions', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.staff_sessions x;
create temp table target_before as
select t, (private.test_data_counts(private.test_data_snapshot()) ->> t)::integer as n from unnest(private.test_data_tables()) t;
grant select on keep_before, target_before to authenticated;

-- Access control.
select ok(not has_function_privilege('anon','public.admin_reset_test_data(text)','execute'),'anon cannot execute the reset');
select ok(not has_table_privilege('authenticated','public.data_reset_archives','select'),'clients cannot read backup archives directly');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"9a000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}',true);
select throws_ok($$select public.admin_reset_test_data('초기화')$$,'42501','active administrator access is required','staff cannot run the reset');
select throws_ok($$select public.admin_test_data_reset_status()$$,'42501','active administrator access is required','staff cannot see reset status');
select throws_ok($$select public.admin_export_test_data()$$,'42501','active administrator access is required','staff cannot export test data');

-- Admin: wrong confirmation does nothing.
select set_config('request.jwt.claims','{"sub":"9a000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":false}',true);
select throws_ok($$select public.admin_reset_test_data('초기 화')$$,'22023','confirmation text must be 초기화','typed confirmation must match exactly');
select is((public.admin_test_data_reset_status() -> 'counts' ->> 'table_sessions')::integer,
  (select n from target_before where t='table_sessions'),'status counts show what would be deleted');
select is((public.admin_export_test_data() -> 'rowCounts' ->> 'payments')::integer,
  (select n from target_before where t='payments'),'backup export without deleting returns the data');

-- Admin: the reset.
create temp table reset_result(r jsonb);
grant insert, select on reset_result to authenticated;
insert into reset_result select public.admin_reset_test_data('초기화');
select ok((select r ? 'archiveId' from reset_result),'reset returns the backup archive id');
select is((select (r -> 'rowCounts' ->> 'coin_transactions')::integer from reset_result),
  (select n from target_before where t='coin_transactions'),'backup row counts match the data before reset');
select ok((select jsonb_path_exists(r, '$.data.table_sessions[*] ? (@.id == "9a200000-0000-4000-8000-000000000001")') from reset_result),'returned backup contains the fixture session');
reset role;

-- Targets are gone.
select is((select count(*) from public.table_sessions),0::bigint,'table sessions (rounds) are deleted');
select is((select count(*) from public.orders) + (select count(*) from public.order_items) + (select count(*) from public.order_item_fulfillments),0::bigint,'orders, items and fulfillments are deleted');
select is((select count(*) from public.order_item_cancellations) + (select count(*) from public.order_item_cancellation_batches),0::bigint,'cancellation records are deleted');
select is((select count(*) from public.payments),0::bigint,'sales (payments) are deleted');
select is((select count(*) from public.benefit_applications) + (select count(*) from public.benefit_allocations) + (select count(*) from public.benefit_coin_reclaims),0::bigint,'benefit records are deleted');
select is((select count(*) from public.coin_transactions),0::bigint,'coin ledger (earn and use) is deleted');
select is((select count(*) from public.meeting_reservations) + (select count(*) from public.meeting_reservation_items) + (select count(*) from public.meeting_reservation_events),0::bigint,'meeting reservations are deleted');

-- Settings survive byte for byte.
select is_empty($$select k.t from keep_before k join (
  select 'menu_items' t, md5(coalesce(string_agg(x::text, '|' order by x::text), '')) h from public.menu_items x
  union all select 'menu_set_components', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.menu_set_components x
  union all select 'physical_tables', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.physical_tables x
  union all select 'staff', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.staff x
  union all select 'app_settings', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.app_settings x
  union all select 'admin_profiles', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.admin_profiles x
  union all select 'expenses', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.expenses x
  union all select 'staff_sessions', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.staff_sessions x
) a on a.t = k.t where a.h <> k.h$$,'menus, sets, tables, staff, settings, admins, expenses and logins are unchanged');

-- Backup stored server-side and audited.
select is((select (row_counts ->> 'order_items')::integer from public.data_reset_archives where id = (select (r ->> 'archiveId')::uuid from reset_result)),
  (select n from target_before where t='order_items'),'backup archive is stored in the database');
select is((select count(*) from public.audit_logs where action='TEST_DATA_RESET' and entity_id = (select r ->> 'archiveId' from reset_result)),1::bigint,'reset is recorded in the audit log');

-- The POS keeps working after the reset.
set local role service_role;
insert into public.table_sessions(id,physical_table_id,opened_by_staff_id) values('9a200000-0000-4000-8000-000000000009','9a100000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001');
select lives_ok($$select * from public.place_order('9a200000-0000-4000-8000-000000000009','00000000-0000-4000-8000-000000000001','[{"menu_item_id":"20000000-0000-4000-8000-000000000003","quantity":1}]'::jsonb,null,'reset-after-order')$$,'orders work right after the reset');
reset role;

-- Lock for real operation (one-way).
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"9a000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":false}',true);
select throws_ok($$select public.admin_lock_test_data_reset('운영')$$,'22023','confirmation text must be 운영 전환','lock needs its own typed confirmation');
select is(public.admin_lock_test_data_reset('운영 전환'),true,'admin locks the reset for real operation');
select is((public.admin_test_data_reset_status() ->> 'locked')::boolean,true,'status reports the lock');
select throws_ok($$select public.admin_reset_test_data('초기화')$$,'55000','test data reset is locked','reset is refused once locked');
reset role;

select * from finish();
rollback;
