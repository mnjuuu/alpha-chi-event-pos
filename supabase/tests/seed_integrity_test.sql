begin;
select plan(10);

select is((select count(*) from public.staff), 0::bigint, 'preview seed contains no staff identities');
select is((select count(*) from public.physical_tables), 21::bigint, '21 physical tables are seeded');
select is((select count(*) from public.menu_items), 33::bigint, '33 menu items are seeded');
select is((select count(*) from public.menu_items where category = 'SET'), 6::bigint, '6 set menus are seeded');
select ok(
  (select bool_and(coin_redeem_cost = 3) from public.menu_items where category = 'SET'),
  'all set menus cost exactly 3 coins to redeem'
);
select is(
  (select count(*) from public.menu_items where category = 'SET' and coin_redeem_cost is distinct from 3),
  0::bigint,
  'no set menu has a null or non-3 coin redemption cost'
);
select is((select count(*) from public.menu_set_components), 12::bigint, '12 set component relations are seeded');
select is((select count(*) from public.app_settings), 9::bigint, '9 operating settings are seeded');
select is(
  (select count(*) from public.app_settings where status = 'UNCONFIRMED'),
  4::bigint,
  'unconfirmed operating policies remain explicitly unconfirmed'
);
select is(
  (select count(*) from public.orders)
  + (select count(*) from public.payments)
  + (select count(*) from public.coin_transactions),
  0::bigint,
  'preview seed contains no order, payment, or coin ledger data'
);

select * from finish();
rollback;
