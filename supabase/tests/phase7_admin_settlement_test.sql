begin;
select plan(19);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_anonymous
) values
  ('99100000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', null, '', now(),
   '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true),
  ('99100000-0000-4000-8000-000000000002', 'authenticated', 'authenticated',
   'settlement-admin@example.invalid', '', now(),
   '{"provider":"email","providers":["email"]}', '{}', now(), now(), false);

insert into public.admin_profiles(auth_user_id, email, is_active, mfa_required)
values ('99100000-0000-4000-8000-000000000002', 'settlement-admin@example.invalid', true, false);

insert into public.physical_tables(id, code, label, zone, kind, capacity, x, y, width, height)
values
  ('99100000-0000-4000-8000-000000000011', 'Z81', 'settlement general', 'Z', 'GENERAL', 4, 1, 1, 10, 10),
  ('99100000-0000-4000-8000-000000000012', 'Z82', 'settlement meeting', 'Z', 'MEETING', 8, 12, 1, 10, 10);

insert into public.meeting_reservations(
  id, physical_table_id, starts_at, guest_display_name, party_size, deposit_amount,
  deposit_confirmed, deposit_confirmed_at, status, created_by_staff_id,
  updated_by_staff_id, idempotency_key, menu_confirmed_at, closed_at
) values (
  '99100000-0000-4000-8000-000000000020', '99100000-0000-4000-8000-000000000012',
  '2026-10-30 19:00:00+09', 'settlement guest', 4, 30000, true, now(), 'CLOSED',
  '00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001',
  'settlement-meeting-reservation', now(), now()
);

insert into public.meeting_reservation_items(
  meeting_reservation_id, menu_item_id, menu_role, quantity, unit_price_snapshot
) values (
  '99100000-0000-4000-8000-000000000020',
  '20000000-0000-4000-8000-000000000001', 'MAIN', 1, 12000
);

insert into public.table_sessions(
  id, physical_table_id, meeting_reservation_id, status, opened_by_staff_id,
  closed_by_staff_id, closed_at
) values
  ('99100000-0000-4000-8000-000000000031', '99100000-0000-4000-8000-000000000011', null,
   'CLOSED', '00000000-0000-4000-8000-000000000001', '00000000-0000-4000-8000-000000000001', now()),
  ('99100000-0000-4000-8000-000000000032', '99100000-0000-4000-8000-000000000012',
   '99100000-0000-4000-8000-000000000020', 'CLOSED', '00000000-0000-4000-8000-000000000001',
   '00000000-0000-4000-8000-000000000001', now());

insert into public.orders(id, table_session_id, idempotency_key, created_by_staff_id)
values ('99100000-0000-4000-8000-000000000041', '99100000-0000-4000-8000-000000000031',
        'settlement-reward-order', '00000000-0000-4000-8000-000000000001');
insert into public.order_items(
  id, order_id, menu_item_id, menu_name_snapshot, unit_price_snapshot, quantity,
  item_type, coin_earn_per_unit_snapshot, coin_redeem_cost_snapshot
) values (
  '99100000-0000-4000-8000-000000000042', '99100000-0000-4000-8000-000000000041',
  '20000000-0000-4000-8000-000000000031', 'settlement coin reward', 2000, 2,
  'COIN_REWARD', 0, 5
);

insert into public.benefit_applications(
  table_session_id, benefit_type, amount, applied_by_staff_id, idempotency_key
) values (
  '99100000-0000-4000-8000-000000000031', 'MEMBER_PERCENT', 1200,
  '00000000-0000-4000-8000-000000000001', 'settlement-member-percent'
);

insert into public.payments(
  table_session_id, gross_amount, member_discount_amount, manual_discount_amount,
  collected_amount, settlement_base_amount, owner_share_amount,
  settlement_policy_snapshot, idempotency_key, completed_by_staff_id, transfer_confirmed
) values
  ('99100000-0000-4000-8000-000000000031', 12000, 1200, 300, 10500, 12000, 6000,
   '{"general_owner_share_percent":50}', 'settlement-general-payment',
   '00000000-0000-4000-8000-000000000001', true),
  ('99100000-0000-4000-8000-000000000032', 4000, 0, 0, 4000, 4000, 0,
   '{"meeting_settlement":"UNCONFIRMED"}', 'settlement-meeting-payment',
   '00000000-0000-4000-8000-000000000001', true);

select ok(not has_function_privilege('anon', 'public.admin_settlement_overview()', 'execute'),
  'anon cannot execute settlement overview');
select ok(has_function_privilege('authenticated', 'public.admin_settlement_overview()', 'execute'),
  'authenticated can reach administrator check');

set local role authenticated;
select set_config('request.jwt.claims',
  '{"sub":"99100000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}', true);
select throws_ok('select public.admin_settlement_overview()', '42501',
  'active administrator access is required', 'anonymous user is rejected');

select set_config('request.jwt.claims',
  '{"sub":"99100000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":false}', true);
create temporary table settlement_result(payload jsonb) on commit drop;
insert into settlement_result select public.admin_settlement_overview();

select is((select jsonb_typeof(payload) from settlement_result), 'object', 'administrator receives one object');
select is((select (payload #>> '{confirmedGeneral,grossAmount}')::integer from settlement_result),
  (select coalesce(sum(p.gross_amount), 0)::integer from public.payments p
   join public.table_sessions ts on ts.id=p.table_session_id join public.physical_tables pt on pt.id=ts.physical_table_id
   where p.status='COMPLETED' and pt.kind='GENERAL'), 'general gross matches completed snapshots');
select is((select (payload #>> '{confirmedGeneral,ownerShareAmount}')::integer from settlement_result),
  (select coalesce(sum(p.owner_share_amount), 0)::integer from public.payments p
   join public.table_sessions ts on ts.id=p.table_session_id join public.physical_tables pt on pt.id=ts.physical_table_id
   where p.status='COMPLETED' and pt.kind='GENERAL'), 'owner share matches completed general snapshots');
select is((select payload #>> '{confirmedGeneral,ownerSharePolicy}' from settlement_result),
  'GROSS_BEFORE_DISCOUNT_50_PERCENT', 'confirmed owner policy is explicit');
select is((select payload #>> '{confirmedGeneral,memberPercentPolicy}' from settlement_result),
  'CLUB_FULL', 'member percent responsibility is explicit');
select is((select (payload #>> '{confirmedGeneral,memberPercentClubBurdenAmount}')::integer from settlement_result),
  (select coalesce(sum(amount),0)::integer from public.benefit_applications where benefit_type='MEMBER_PERCENT' and revoked_at is null
   and table_session_id in (select p.table_session_id from public.payments p where p.status='COMPLETED')),
  'member percent burden uses active benefit snapshots');
select is((select (payload #>> '{unconfirmed,manualDiscountAmount}')::integer from settlement_result),
  (select coalesce(sum(manual_discount_amount),0)::integer from public.payments where status='COMPLETED'),
  'manual discount stays in unconfirmed section');
select is((select (payload #>> '{unconfirmed,coinRewardReferenceAmount}')::integer from settlement_result),
  (select coalesce(sum(oi.unit_price_snapshot*(oi.quantity-oi.cancelled_quantity)),0)::integer from public.order_items oi
   join public.orders o on o.id=oi.order_id where o.status='CONFIRMED' and oi.item_type='COIN_REWARD'),
  'coin reward uses order price snapshots');
select is((select (payload #>> '{unconfirmed,meetingAdditionalOrderCollectedAmount}')::integer from settlement_result),
  (select coalesce(sum(p.collected_amount),0)::integer from public.payments p join public.table_sessions ts on ts.id=p.table_session_id
   where p.status='COMPLETED' and ts.meeting_reservation_id is not null), 'meeting additional collections stay separate');
select is((select (payload #>> '{unconfirmed,meetingConfirmedDepositAmount}')::integer from settlement_result),
  (select coalesce(sum(deposit_amount) filter (where deposit_confirmed and status<>'CANCELLED'),0)::integer from public.meeting_reservations),
  'confirmed deposits stay separate');
select is((select (payload #>> '{unconfirmed,meetingIncludedReferenceAmount}')::integer from settlement_result),
  (select coalesce(sum(mri.unit_price_snapshot*mri.quantity),0)::integer from public.meeting_reservation_items mri
   join public.meeting_reservations mr on mr.id=mri.meeting_reservation_id where mr.status<>'CANCELLED'),
  'meeting included reference uses saved snapshots');
select is((select (payload #>> '{recordedExpenses,amount}')::integer from settlement_result),
  (select coalesce(sum(amount),0)::integer from public.expenses), 'recorded expenses are visible');
select is((select payload #>> '{recordedExpenses,includedInFinalSettlement}' from settlement_result),
  'false', 'expenses are not silently included in final settlement');
select is((select payload #>> '{finalSettlement,available}' from settlement_result),
  'false', 'final settlement is deliberately unavailable');
select is((select payload #>> '{finalSettlement,reason}' from settlement_result),
  'UNCONFIRMED_POLICIES_REMAIN', 'unavailable reason is explicit');
select is((select (payload #>> '{confirmedGeneral,ownerShareAmount}')::integer from settlement_result),
  (select (payload #>> '{confirmedGeneral,grossAmount}')::integer / 2 from settlement_result),
  'test scenario confirms owner share is 50 percent of gross');

select * from finish();
rollback;
