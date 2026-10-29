begin;
select plan(20);

insert into auth.users(id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,is_anonymous)
values
('99200000-0000-4000-8000-000000000001','authenticated','authenticated',null,'',now(),'{"provider":"anonymous","providers":["anonymous"]}','{}',now(),now(),true),
('99200000-0000-4000-8000-000000000002','authenticated','authenticated','expense-admin@example.invalid','',now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),false);
insert into public.admin_profiles(auth_user_id,email,is_active,mfa_required)
values('99200000-0000-4000-8000-000000000002','expense-admin@example.invalid',true,false);

select ok(not has_function_privilege('anon','public.admin_record_expense(text,integer,timestamptz,text)','execute'),'anon cannot record expenses');
select ok(not has_function_privilege('anon','public.admin_correct_expense(uuid,integer,text,text)','execute'),'anon cannot correct expenses');
select ok(not has_function_privilege('anon','public.admin_expense_settings_overview()','execute'),'anon cannot read expense settings overview');

set local role authenticated;
select set_config('request.jwt.claims','{"sub":"99200000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}',true);
select throws_ok($$select public.admin_record_expense('blocked',1000,now(),'expense-blocked-key')$$,'42501','active administrator access is required','anonymous expense write is rejected');
select throws_ok('select public.admin_expense_settings_overview()','42501','active administrator access is required','anonymous expense read is rejected');

select set_config('request.jwt.claims','{"sub":"99200000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":false}',true);
create temporary table expense_ids(kind text,id uuid) on commit drop;
insert into expense_ids select 'original',expense_id from public.admin_record_expense('테스트 소모품',10000,now(),'expense-test-original');
select ok((select id is not null from expense_ids where kind='original'),'administrator records an expense');
select is((select was_created from public.admin_record_expense('테스트 소모품',10000,now(),'expense-test-original')),false,'record replay is idempotent');
select is(private.effective_expense_amount(),10000,'original expense is effective');
select is((select count(*)::integer from public.audit_logs where action='EXPENSE_RECORDED' and entity_id=(select id::text from expense_ids where kind='original')),1,'record action is audited');

insert into expense_ids select 'correction',expense_id from public.admin_correct_expense((select id from expense_ids where kind='original'),8000,'영수증 금액 정정','expense-test-correction');
select ok((select id is not null from expense_ids where kind='correction'),'administrator appends a correction');
select is((select count(*)::integer from public.expenses where id=(select id from expense_ids where kind='original')),1,'original row remains');
select is(private.effective_expense_amount(),8000,'effective total uses corrected leaf');
select throws_ok(format('select public.admin_correct_expense(%L,7000,%L,%L)',(select id from expense_ids where kind='original'),'duplicate correction','expense-test-duplicate'),
  '55000','expense already has a correction','a prior entry cannot receive two correction branches');

insert into expense_ids select 'cancellation',expense_id from public.admin_correct_expense((select id from expense_ids where kind='correction'),null::integer,'구매 취소','expense-test-cancellation');
select ok((select id is not null from expense_ids where kind='cancellation'),'administrator appends a cancellation');
select is(private.effective_expense_amount(),0,'cancelled chain contributes zero effective expense');
select is((select count(*)::integer from public.audit_logs where action in ('EXPENSE_RECORDED','EXPENSE_CORRECTED','EXPENSE_CANCELLED') and entity_type='expense'),3,'all expense changes are audited');
select throws_ok($$select public.admin_record_expense('잘못된 금액',-1,now(),'expense-test-negative')$$,'22023','invalid expense request','negative expense is rejected');
select is((select jsonb_typeof(public.admin_expense_settings_overview()->'settings')),'array','settings are returned as a bounded list');
select is((select count(*)::integer from public.app_settings where status='UNCONFIRMED'),
  (select count(*)::integer from jsonb_array_elements(public.admin_expense_settings_overview()->'settings') s where s->>'status'='UNCONFIRMED'),
  'unconfirmed settings remain visibly unconfirmed');
select is((select was_created from public.admin_correct_expense((select id from expense_ids where kind='original'),8000,'영수증 금액 정정','expense-test-correction')),false,'correction replay is idempotent');

select * from finish();
rollback;
