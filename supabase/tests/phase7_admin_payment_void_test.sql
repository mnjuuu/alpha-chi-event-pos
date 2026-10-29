begin;
select plan(24);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,is_anonymous) values
('99400000-0000-4000-8000-000000000001','authenticated','authenticated',null,'',now(),'{"provider":"anonymous","providers":["anonymous"]}','{}',now(),now(),true),
('99400000-0000-4000-8000-000000000002','authenticated','authenticated','void-admin@example.invalid','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),false);
insert into public.staff_sessions(auth_user_id,staff_id,expires_at) values('99400000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()+interval '8 hours');
insert into public.admin_profiles(auth_user_id,email,is_active,mfa_required) values('99400000-0000-4000-8000-000000000002','void-admin@example.invalid',true,false);
insert into public.physical_tables(id,code,label,zone,kind,capacity,x,y,width,height) values
('99400000-0000-4000-8000-000000000011','Z61','void safe','Z','GENERAL',4,1,1,10,10),
('99400000-0000-4000-8000-000000000012','Z62','void later','Z','GENERAL',4,12,1,10,10),
('99400000-0000-4000-8000-000000000013','Z63','void meeting','Z','MEETING',8,23,1,10,10);
insert into public.meeting_reservations(id,physical_table_id,starts_at,guest_display_name,party_size,deposit_amount,deposit_confirmed,status,created_by_staff_id,updated_by_staff_id,idempotency_key,menu_confirmed_at,closed_at)
values('99400000-0000-4000-8000-000000000019','99400000-0000-4000-8000-000000000013','2026-10-30 19:00+09','void meeting',4,0,false,'CLOSED','00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','void-meeting-reservation',now(),now());
insert into public.table_sessions(id,physical_table_id,meeting_reservation_id,status,version,opened_by_staff_id,closed_by_staff_id,opened_at,closed_at) values
('99400000-0000-4000-8000-000000000021','99400000-0000-4000-8000-000000000011',null,'CLOSED',2,'00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()-interval '3 hours',now()-interval '2 hours'),
('99400000-0000-4000-8000-000000000022','99400000-0000-4000-8000-000000000012',null,'CLOSED',2,'00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()-interval '4 hours',now()-interval '3 hours'),
('99400000-0000-4000-8000-000000000023','99400000-0000-4000-8000-000000000012',null,'CLOSED',2,'00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()-interval '2 hours',now()-interval '1 hour'),
('99400000-0000-4000-8000-000000000024','99400000-0000-4000-8000-000000000013','99400000-0000-4000-8000-000000000019','CLOSED',2,'00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()-interval '2 hours',now()-interval '1 hour');
insert into public.orders(id,table_session_id,idempotency_key,created_by_staff_id) values('99400000-0000-4000-8000-000000000031','99400000-0000-4000-8000-000000000021','void-safe-order','00000000-0000-4000-8000-000000000001');
insert into public.order_items(order_id,menu_item_id,menu_name_snapshot,unit_price_snapshot,quantity,item_type,coin_earn_per_unit_snapshot) values('99400000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000029','void item',10000,1,'PAID',0);
insert into public.payments(id,table_session_id,gross_amount,collected_amount,settlement_base_amount,owner_share_amount,settlement_policy_snapshot,idempotency_key,completed_by_staff_id,transfer_confirmed,table_session_version_snapshot) values
('99400000-0000-4000-8000-000000000041','99400000-0000-4000-8000-000000000021',10000,10000,10000,5000,'{"test":true}','void-safe-payment','00000000-0000-4000-8000-000000000001',true,2),
('99400000-0000-4000-8000-000000000042','99400000-0000-4000-8000-000000000022',5000,5000,5000,2500,'{"test":true}','void-later-payment','00000000-0000-4000-8000-000000000001',true,2),
('99400000-0000-4000-8000-000000000043','99400000-0000-4000-8000-000000000024',4000,4000,4000,0,'{"meeting_settlement":"UNCONFIRMED"}','void-meeting-payment','00000000-0000-4000-8000-000000000001',true,2);

select ok(not has_function_privilege('anon','public.admin_void_payment(uuid,text,text)','execute'),'anon cannot execute payment void');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"99400000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}',true);
select throws_ok($$select public.admin_void_payment('99400000-0000-4000-8000-000000000041','staff void','void-staff-attempt')$$,'42501','active administrator access is required','staff cannot void payment');
select set_config('request.jwt.claims','{"sub":"99400000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":false}',true);
select is((select count(*) from jsonb_array_elements(public.admin_payment_void_candidates()) candidate
  where candidate->>'paymentId' in (
    '99400000-0000-4000-8000-000000000041',
    '99400000-0000-4000-8000-000000000042',
    '99400000-0000-4000-8000-000000000043'
  )),3::bigint,'administrator sees all fixture completed candidates even when existing data is present');
select is((select was_voided from public.admin_void_payment('99400000-0000-4000-8000-000000000041','입금 확인 오류','void-safe-action')),true,'safe latest payment is voided');
select is((select status from public.payments where id='99400000-0000-4000-8000-000000000041'),'VOIDED','original payment becomes voided');
select is((select voided_by_auth_user_id from public.payments where id='99400000-0000-4000-8000-000000000041'),'99400000-0000-4000-8000-000000000002'::uuid,'administrator actor is stored');
select is((select void_reason from public.payments where id='99400000-0000-4000-8000-000000000041'),'입금 확인 오류','void reason is stored');
select is((select status from public.table_sessions where id='99400000-0000-4000-8000-000000000021'),'CHECKOUT_PENDING','original session returns to checkout pending');
select is((select closed_at from public.table_sessions where id='99400000-0000-4000-8000-000000000021'),null::timestamptz,'reopened session clears closed time');
select is((select version from public.table_sessions where id='99400000-0000-4000-8000-000000000021'),3,'void increments session version');
select is((select count(*)::integer from public.audit_logs where action='PAYMENT_VOIDED' and entity_id='99400000-0000-4000-8000-000000000041'),1,'void is audited once');
select is((select was_voided from public.admin_void_payment('99400000-0000-4000-8000-000000000041','입금 확인 오류','void-safe-action')),false,'same void request is idempotent');
select throws_ok($$select public.admin_void_payment('99400000-0000-4000-8000-000000000041','other reason','void-other-action')$$,'55000','payment already voided','different second void is rejected');

set local role service_role;
create temporary table replacement_payment(id uuid) on commit drop;
insert into replacement_payment select payment_id from public.complete_checkout('99400000-0000-4000-8000-000000000021',3,true,'00000000-0000-4000-8000-000000000001','void-replacement-payment');
select is((select collected_amount from public.payments where id=(select id from replacement_payment)),10000,'replacement checkout collects current amount');
select is((select corrects_payment_id from public.payments where id=(select id from replacement_payment)),'99400000-0000-4000-8000-000000000041'::uuid,'replacement links to voided payment');
select is((select count(*)::integer from public.payments where table_session_id='99400000-0000-4000-8000-000000000021'),2,'original and replacement are both preserved');
select is((select count(*)::integer from public.payments where table_session_id='99400000-0000-4000-8000-000000000021' and status='COMPLETED'),1,'only replacement is completed');
select is((select status from public.table_sessions where id='99400000-0000-4000-8000-000000000021'),'CLOSED','replacement closes session again');

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"99400000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":false}',true);
select throws_ok($$select public.admin_void_payment('99400000-0000-4000-8000-000000000042','later exists','void-later-action')$$,'55000','later table session exists','later session blocks unsafe void');
select is((select status from public.payments where id='99400000-0000-4000-8000-000000000042'),'COMPLETED','blocked later-session payment remains completed');
select throws_ok($$select public.admin_void_payment('99400000-0000-4000-8000-000000000043','meeting attempt','void-meeting-action')$$,'55000','meeting payment void policy is unconfirmed','meeting void is blocked');
select is((select status from public.payments where id='99400000-0000-4000-8000-000000000043'),'COMPLETED','blocked meeting payment remains completed');
select is((select count(*)::integer from public.payments where status='VOIDED' and id in (
  '99400000-0000-4000-8000-000000000041',
  '99400000-0000-4000-8000-000000000042',
  '99400000-0000-4000-8000-000000000043'
)),1,'only explicitly safe fixture payment is voided');
select is((select count(*)::integer from public.audit_logs where action='PAYMENT_VOIDED'
  and entity_id='99400000-0000-4000-8000-000000000041'),1,'blocked fixture attempts create no audit rows');
select * from finish();
rollback;
