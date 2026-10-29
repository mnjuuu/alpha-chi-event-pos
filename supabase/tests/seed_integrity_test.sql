begin;
select plan(8);

select is((select count(*) from public.staff), 27::bigint, '27 staff members are seeded');
select is((select count(distinct code_lookup) from public.staff), 27::bigint, 'staff lookup values are unique');
select ok(
  (select bool_and(length(code_lookup) = 64 and code_hash like '$2b$10$%') from public.staff),
  'staff codes are stored only as lookup and bcrypt hashes'
);
select is((select count(*) from public.physical_tables), 21::bigint, '21 physical tables are seeded');
select is((select count(*) from public.menu_items), 33::bigint, '33 menu items are seeded');
select is((select count(*) from public.menu_items where category = 'SET'), 6::bigint, '6 set menus are seeded');
select is((select count(*) from public.menu_set_components), 12::bigint, '12 set component relations are seeded');
select is(
  (select count(*) from public.app_settings where status = 'UNCONFIRMED'),
  4::bigint,
  'unconfirmed operating policies remain explicitly unconfirmed'
);

select * from finish();
rollback;
