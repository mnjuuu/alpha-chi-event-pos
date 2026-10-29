begin;
select plan(25);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_anonymous
)
values
  (
    '99000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', null, '', now(),
    '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true
  ),
  (
    '99000000-0000-4000-8000-000000000002', 'authenticated', 'authenticated', null, '', now(),
    '{"provider":"anonymous","providers":["anonymous"]}', '{}', now(), now(), true
  ),
  (
    '99000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated',
    'overview-admin@example.invalid', '', now(),
    '{"provider":"email","providers":["email"]}', '{}', now(), now(), false
  );

insert into public.staff_sessions(auth_user_id, staff_id, expires_at)
values (
  '99000000-0000-4000-8000-000000000002',
  '00000000-0000-4000-8000-000000000001',
  now() + interval '8 hours'
);

insert into public.admin_profiles(auth_user_id, email, is_active, mfa_required)
values (
  '99000000-0000-4000-8000-000000000003',
  'overview-admin@example.invalid', true, false
);

insert into public.physical_tables(
  id, code, label, zone, kind, capacity, is_active, x, y, width, height
)
values
  ('99000000-0000-4000-8000-000000000011', 'Z91', 'Z91 empty', 'Z', 'GENERAL', 4, true, 1, 1, 10, 10),
  ('99000000-0000-4000-8000-000000000012', 'Z92', 'Z92 occupied', 'Z', 'GENERAL', 4, true, 12, 1, 10, 10),
  ('99000000-0000-4000-8000-000000000013', 'Z93', 'Z93 checkout', 'Z', 'GENERAL', 4, true, 23, 1, 10, 10),
  ('99000000-0000-4000-8000-000000000014', 'Z94', 'Z94 reserved', 'Z', 'MEETING', 8, true, 34, 1, 10, 10);

insert into public.table_sessions(
  id, physical_table_id, status, opened_by_staff_id, closed_by_staff_id, closed_at
)
values
  (
    '99000000-0000-4000-8000-000000000021',
    '99000000-0000-4000-8000-000000000011', 'CLOSED',
    '00000000-0000-4000-8000-000000000001',
    '00000000-0000-4000-8000-000000000001', now()
  ),
  (
    '99000000-0000-4000-8000-000000000022',
    '99000000-0000-4000-8000-000000000012', 'OPEN',
    '00000000-0000-4000-8000-000000000001', null, null
  ),
  (
    '99000000-0000-4000-8000-000000000023',
    '99000000-0000-4000-8000-000000000013', 'CHECKOUT_PENDING',
    '00000000-0000-4000-8000-000000000001', null, null
  );

insert into public.orders(id, table_session_id, idempotency_key, created_by_staff_id)
values
  (
    '99000000-0000-4000-8000-000000000031',
    '99000000-0000-4000-8000-000000000022', 'overview-order-paid',
    '00000000-0000-4000-8000-000000000001'
  ),
  (
    '99000000-0000-4000-8000-000000000032',
    '99000000-0000-4000-8000-000000000022', 'overview-order-reward',
    '00000000-0000-4000-8000-000000000001'
  );

insert into public.order_items(
  id, order_id, menu_item_id, menu_name_snapshot, unit_price_snapshot,
  quantity, item_type, coin_earn_per_unit_snapshot, coin_redeem_cost_snapshot
)
values
  (
    '99000000-0000-4000-8000-000000000041',
    '99000000-0000-4000-8000-000000000031',
    '20000000-0000-4000-8000-000000000029', 'overview paid', 5000,
    2, 'PAID', 1, null
  ),
  (
    '99000000-0000-4000-8000-000000000042',
    '99000000-0000-4000-8000-000000000032',
    '20000000-0000-4000-8000-000000000031', 'overview reward', 2000,
    1, 'COIN_REWARD', 0, 5
  );

insert into public.benefit_applications(
  id, table_session_id, benefit_type, amount, applied_by_staff_id,
  idempotency_key, coin_reclaim_required_quantity
)
values
  (
    '99000000-0000-4000-8000-000000000051',
    '99000000-0000-4000-8000-000000000023', 'MEMBER_PERCENT', 1000,
    '00000000-0000-4000-8000-000000000001', 'overview-member-percent', 0
  ),
  (
    '99000000-0000-4000-8000-000000000052',
    '99000000-0000-4000-8000-000000000022', 'MEMBER_DRINK_SERVICE', 10000,
    '00000000-0000-4000-8000-000000000001', 'overview-member-drink', 2
  );

insert into public.benefit_coin_reclaims(
  benefit_application_id, quantity, confirmed_by_staff_id, idempotency_key
)
values (
  '99000000-0000-4000-8000-000000000052', 1,
  '00000000-0000-4000-8000-000000000001', 'overview-coin-reclaim'
);

insert into public.coin_transactions(
  table_session_id, order_item_id, transaction_type, delta, item_quantity,
  reason, idempotency_key, created_by_staff_id
)
values
  (
    '99000000-0000-4000-8000-000000000022',
    '99000000-0000-4000-8000-000000000041', 'EARN', 2, 2,
    'overview earn', 'overview-coin-earn',
    '00000000-0000-4000-8000-000000000001'
  ),
  (
    '99000000-0000-4000-8000-000000000022',
    '99000000-0000-4000-8000-000000000042', 'REDEEM', -5, 1,
    'overview redeem', 'overview-coin-redeem',
    '00000000-0000-4000-8000-000000000001'
  );

insert into public.payments(
  id, table_session_id, gross_amount, member_discount_amount, collected_amount,
  settlement_base_amount, owner_share_amount, settlement_policy_snapshot,
  idempotency_key, completed_by_staff_id, transfer_confirmed
)
values (
  '99000000-0000-4000-8000-000000000061',
  '99000000-0000-4000-8000-000000000021', 10000, 1000, 9000,
  10000, 5000, '{"test":true}', 'overview-payment',
  '00000000-0000-4000-8000-000000000001', true
);

insert into public.meeting_reservations(
  id, physical_table_id, starts_at, guest_display_name, party_size,
  deposit_amount, deposit_confirmed, deposit_confirmed_at, status,
  created_by_staff_id, updated_by_staff_id, idempotency_key, menu_confirmed_at
)
values (
  '99000000-0000-4000-8000-000000000071',
  '99000000-0000-4000-8000-000000000014', now() + interval '1 day',
  'overview guest', 4, 30000, true, now(), 'MENU_CONFIRMED',
  '00000000-0000-4000-8000-000000000001',
  '00000000-0000-4000-8000-000000000001', 'overview-meeting', now()
);

insert into public.meeting_reservation_items(
  meeting_reservation_id, menu_item_id, menu_role, quantity, unit_price_snapshot
)
values (
  '99000000-0000-4000-8000-000000000071',
  '20000000-0000-4000-8000-000000000001', 'MAIN', 1, 12000
);

select ok(
  not has_function_privilege('anon', 'public.admin_operational_overview()', 'execute'),
  'anon role cannot execute admin overview'
);
select ok(
  has_function_privilege('authenticated', 'public.admin_operational_overview()', 'execute'),
  'authenticated role can reach the function before its admin check'
);

set local role authenticated;
select set_config(
  'request.jwt.claims',
  '{"sub":"99000000-0000-4000-8000-000000000001","role":"authenticated","aal":"aal1","is_anonymous":true}',
  true
);
select throws_ok(
  'select public.admin_operational_overview()',
  '42501', 'active administrator access is required',
  'unverified anonymous user cannot load admin overview'
);

select set_config(
  'request.jwt.claims',
  '{"sub":"99000000-0000-4000-8000-000000000002","role":"authenticated","aal":"aal1","is_anonymous":true}',
  true
);
select throws_ok(
  'select public.admin_operational_overview()',
  '42501', 'active administrator access is required',
  'verified staff cannot load admin overview'
);

select set_config(
  'request.jwt.claims',
  '{"sub":"99000000-0000-4000-8000-000000000003","role":"authenticated","aal":"aal1","is_anonymous":false}',
  true
);

create temporary table overview_result(payload jsonb) on commit drop;
insert into overview_result select public.admin_operational_overview();

select is((select jsonb_typeof(payload) from overview_result), 'object', 'overview returns an object');
select ok(
  (select length(payload ->> 'generatedAt') > 0 from overview_result),
  'overview includes its generation time'
);
select is(
  (select (payload #>> '{tables,total}')::integer from overview_result),
  (select count(*)::integer from public.physical_tables where is_active),
  'table total matches active physical tables'
);
select is(
  (select item ->> 'status' from overview_result, jsonb_array_elements(payload #> '{tables,items}') item where item ->> 'code' = 'Z91'),
  'EMPTY', 'empty table status is reported'
);
select is(
  (select item ->> 'status' from overview_result, jsonb_array_elements(payload #> '{tables,items}') item where item ->> 'code' = 'Z92'),
  'OCCUPIED', 'open table status is reported'
);
select is(
  (select item ->> 'status' from overview_result, jsonb_array_elements(payload #> '{tables,items}') item where item ->> 'code' = 'Z93'),
  'CHECKOUT_PENDING', 'checkout-pending table status is reported'
);
select is(
  (select item ->> 'status' from overview_result, jsonb_array_elements(payload #> '{tables,items}') item where item ->> 'code' = 'Z94'),
  'RESERVED', 'future meeting reservation status is reported'
);
select is(
  (select (item ->> 'unpaidAmount')::integer from overview_result, jsonb_array_elements(payload #> '{tables,items}') item where item ->> 'code' = 'Z92'),
  10000, 'table unpaid amount excludes coin reward reference value'
);
select is(
  (select (payload #>> '{payments,completedCount}')::integer from overview_result),
  (select count(*)::integer from public.payments where status = 'COMPLETED'),
  'completed payment count matches source rows'
);
select is(
  (select (payload #>> '{payments,grossAmount}')::integer from overview_result),
  (select coalesce(sum(gross_amount), 0)::integer from public.payments where status = 'COMPLETED'),
  'payment gross matches completed payments'
);
select is(
  (select (payload #>> '{payments,memberDiscountAmount}')::integer from overview_result),
  (select coalesce(sum(member_discount_amount), 0)::integer from public.payments where status = 'COMPLETED'),
  'member discount matches completed payment snapshots'
);
select is(
  (select (payload #>> '{payments,collectedAmount}')::integer from overview_result),
  (select coalesce(sum(collected_amount), 0)::integer from public.payments where status = 'COMPLETED'),
  'collected amount matches completed payments'
);
select is(
  (select (payload #>> '{benefits,memberPercentAmount}')::integer from overview_result),
  (select coalesce(sum(amount), 0)::integer from public.benefit_applications where revoked_at is null and benefit_type = 'MEMBER_PERCENT'),
  'active member percent benefit amount matches source rows'
);
select is(
  (select (payload #>> '{benefits,pendingCoinReclaimQuantity}')::integer from overview_result),
  (select coalesce(sum(greatest(ba.coin_reclaim_required_quantity - coalesce(bcr.quantity, 0), 0)), 0)::integer
   from public.benefit_applications ba
   left join public.benefit_coin_reclaims bcr on bcr.benefit_application_id = ba.id
   where ba.revoked_at is null),
  'pending physical coin reclaim quantity matches source rows'
);
select is(
  (select (payload #>> '{coins,earned}')::integer from overview_result),
  (select coalesce(sum(delta) filter (where transaction_type = 'EARN'), 0)::integer from public.coin_transactions),
  'earned coin total matches ledger'
);
select is(
  (select (payload #>> '{coins,redeemed}')::integer from overview_result),
  (select coalesce(-sum(delta) filter (where transaction_type = 'REDEEM'), 0)::integer from public.coin_transactions),
  'redeemed coin total is displayed as a positive quantity'
);
select is(
  (select (payload #>> '{unconfirmed,coinRewardReferenceAmount}')::integer from overview_result),
  (select coalesce(sum(oi.unit_price_snapshot * (oi.quantity - oi.cancelled_quantity)), 0)::integer
   from public.orders o join public.order_items oi on oi.order_id = o.id
   where o.status = 'CONFIRMED' and oi.item_type = 'COIN_REWARD'),
  'coin reward menu value is separated as an unconfirmed reference'
);
select is(
  (select (payload #>> '{unconfirmed,confirmedMeetingDepositAmount}')::integer from overview_result),
  (select coalesce(sum(deposit_amount) filter (where deposit_confirmed and status <> 'CANCELLED'), 0)::integer from public.meeting_reservations),
  'confirmed meeting deposits are separated as an unconfirmed settlement item'
);
select is(
  (select (payload #>> '{unconfirmed,meetingIncludedReferenceAmount}')::integer from overview_result),
  (select coalesce(sum(mri.unit_price_snapshot * mri.quantity), 0)::integer
   from public.meeting_reservation_items mri
   join public.meeting_reservations mr on mr.id = mri.meeting_reservation_id
   where mr.status <> 'CANCELLED'),
  'meeting included menu value is separated as an unconfirmed reference'
);
select is(
  (select (payload #>> '{unconfirmed,provisionalOwnerShareAmount}')::integer from overview_result),
  (select coalesce(sum(owner_share_amount) filter (where status = 'COMPLETED' and settlement_status = 'PROVISIONAL'), 0)::integer from public.payments),
  'provisional owner share is not presented as finalized settlement'
);
select is(
  (select (payload #>> '{unconfirmed,unconfirmedSettingCount}')::integer from overview_result),
  (select count(*)::integer from public.app_settings where status = 'UNCONFIRMED'),
  'unconfirmed setting count matches source rows'
);

reset role;
select * from finish();
rollback;
