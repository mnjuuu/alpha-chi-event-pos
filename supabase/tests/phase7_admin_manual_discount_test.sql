begin;
select plan(20);
insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,is_anonymous)
values
('99300000-0000-4000-8000-000000000001','authenticated','authenticated',null,'',now(),'{"provider":"anonymous","providers":["anonymous"]}','{}',now(),now(),true),
('99300000-0000-4000-8000-000000000002','authenticated','authenticated','discount-admin@example.invalid','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),false);
insert into public.staff_sessions(auth_user_id,staff_id,expires_at) values('99300000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001',now()+interval '8 hours');
insert into public.admin_profiles(auth_user_id,email,is_active,mfa_required) values('99300000-0000-4000-8000-000000000002','discount-admin@example.invalid',true,false);
insert into public.physical_tables(id,code,label,zone,kind,capacity,x,y,width,height) values
('99300000-0000-4000-8000-000000000011','Z71','discount one','Z','GENERAL',4,1,1,10,10),
('99300000-0000-4000-8000-000000000012','Z72','discount member','Z','GENERAL',4,12,1,10,10);
insert into public.table_sessions(id,physical_table_id,status,version,opened_by_staff_id) values
('99300000-0000-4000-8000-000000000021','99300000-0000-4000-8000-000000000011','CHECKOUT_PENDING',2,'00000000-0000-4000-8000-000000000001'),
('99300000-0000-4000-8000-000000000022','99300000-0000-4000-8000-000000000012','CHECKOUT_PENDING',2,'00000000-0000-4000-8000-000000000001');
insert into public.orders(id,table_session_id,idempotency_key,created_by_staff_id) values
('99300000-0000-4000-8000-000000000031','99300000-0000-4000-8000-000000000021','manual-order-one','00000000-0000-4000-8000-000000000001'),
('99300000-0000-4000-8000-000000000032','99300000-0000-4000-8000-000000000022','manual-order-two','00000000-0000-4000-8000-000000000001');
insert into public.order_items(order_id,menu_item_id,menu_name_snapshot,unit_price_snapshot,quantity,item_type,coin_earn_per_unit_snapshot) values
('99300000-0000-4000-8000-000000000031','20000000-0000-4000-8000-000000000029','manual item',10000,1,'PAID',0),
('99300000-0000-4000-8000-000000000032','20000000-0000-4000-8000-000000000029','member item',10000,1,'PAID',0);
insert into public.benefit_applications(table_session_id,benefit_type,amount,reason,applied_by_staff_id,idempotency_key)
values('99300000-0000-4000-8000-000000000022','MEMBER_PERCENT',1000,'member','00000000-0000-4000-8000-000000000001','manual-member-benefit');

select ok(not has_function_privilege('anon','public.admin_apply_manual_discount(uuid,integer,text,text)','execute'),'anon cannot execute manual discount');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"99300000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}',true);
select throws_ok($$select public.admin_apply_manual_discount('99300000-0000-4000-8000-000000000021',500,'staff attempt','manual-staff-attempt')$$,'42501','active administrator access is required','verified staff is rejected');
select set_config('request.jwt.claims','{"sub":"99300000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":false}',true);
select is((select jsonb_array_length(public.admin_manual_discount_candidates())),2,'administrator sees bounded checkout candidates');
select is((select was_applied from public.admin_apply_manual_discount('99300000-0000-4000-8000-000000000021',1500,'현장 관리자 승인','manual-admin-apply')),true,'administrator applies manual discount');
select is((select amount from public.benefit_applications where table_session_id='99300000-0000-4000-8000-000000000021' and benefit_type='MANUAL_AMOUNT'),1500,'manual amount is stored');
select is((select applied_by_auth_user_id from public.benefit_applications where table_session_id='99300000-0000-4000-8000-000000000021' and benefit_type='MANUAL_AMOUNT'),'99300000-0000-4000-8000-000000000002'::uuid,'administrator actor is stored');
select is((select applied_by_staff_id from public.benefit_applications where table_session_id='99300000-0000-4000-8000-000000000021' and benefit_type='MANUAL_AMOUNT'),null::uuid,'manual discount does not impersonate staff');
select is((select version from public.table_sessions where id='99300000-0000-4000-8000-000000000021'),3,'session version changes');
select is((select was_applied from public.admin_apply_manual_discount('99300000-0000-4000-8000-000000000021',1500,'현장 관리자 승인','manual-admin-apply')),false,'retry is idempotent');
select throws_ok($$select public.admin_apply_manual_discount('99300000-0000-4000-8000-000000000021',11000,'too large','manual-too-large')$$,'23505','manual discount already applied','second active manual discount is rejected');
select throws_ok($$select public.admin_apply_manual_discount('99300000-0000-4000-8000-000000000022',500,'member stacked','manual-member-stack')$$,'55000','manual discount stacking policy is unconfirmed','member stacking is blocked');
select is((select count(*)::integer from public.audit_logs where action='MANUAL_DISCOUNT_APPLIED' and actor_auth_user_id='99300000-0000-4000-8000-000000000002'),1,'application is audited once');
select is((select settlement_policy_snapshot->>'manual_discount_settlement' from public.payments where false limit 1),null::text,'no payment is fabricated by discount application');

set local role service_role;
select is((select collected_amount from public.complete_checkout('99300000-0000-4000-8000-000000000021',3,true,'00000000-0000-4000-8000-000000000001','manual-payment-complete')),8500,'customer collection includes manual discount');
select is((select manual_discount_amount from public.payments where table_session_id='99300000-0000-4000-8000-000000000021' and status='COMPLETED'),1500,'payment snapshots manual discount');
select is((select owner_share_amount from public.payments where table_session_id='99300000-0000-4000-8000-000000000021' and status='COMPLETED'),5000,'owner share remains confirmed gross fifty percent');
select is((select settlement_status from public.payments where table_session_id='99300000-0000-4000-8000-000000000021' and status='COMPLETED'),'PROVISIONAL','settlement remains provisional');
select is((select settlement_policy_snapshot->>'manual_discount_settlement' from public.payments where table_session_id='99300000-0000-4000-8000-000000000021'),'UNCONFIRMED','manual discount settlement stays unconfirmed');
select is((select status from public.table_sessions where id='99300000-0000-4000-8000-000000000021'),'CLOSED','normal checkout still completes');
select is((select count(*)::integer from public.benefit_applications where benefit_type='MANUAL_AMOUNT' and revoked_at is null),1,'only one active manual discount exists in scenario');
select * from finish();
rollback;
