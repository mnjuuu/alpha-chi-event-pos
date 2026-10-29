begin;
select plan(29);

select ok(
  not has_function_privilege('anon', 'public.place_order(uuid,uuid,jsonb,text,text)', 'execute'),
  'anonymous clients cannot call order placement directly'
);
select ok(
  not has_function_privilege('anon', 'public.cancel_order(uuid,uuid,text)', 'execute'),
  'anonymous clients cannot call cancellation directly'
);
select ok(
  not has_function_privilege(
    'anon',
    'public.record_order_item_fulfillment(uuid,uuid,smallint,uuid,text)',
    'execute'
  ),
  'anonymous clients cannot call fulfillment directly'
);

select ok(
  not has_function_privilege('authenticated', 'public.place_order(uuid,uuid,jsonb,text,text)', 'execute'),
  'authenticated clients cannot call order placement directly'
);
select ok(
  not has_function_privilege('authenticated', 'public.cancel_order(uuid,uuid,text)', 'execute'),
  'authenticated clients cannot call cancellation directly'
);
select ok(
  not has_function_privilege(
    'authenticated',
    'public.record_order_item_fulfillment(uuid,uuid,smallint,uuid,text)',
    'execute'
  ),
  'authenticated clients cannot call fulfillment directly'
);

insert into public.table_sessions(id, physical_table_id, opened_by_staff_id)
values
  (
    '97000000-0000-4000-8000-000000000001',
    '10000000-0000-4000-8000-000000000001',
    '00000000-0000-4000-8000-000000000001'
  ),
  (
    '97000000-0000-4000-8000-000000000002',
    '10000000-0000-4000-8000-000000000002',
    '00000000-0000-4000-8000-000000000001'
  );

update public.table_sessions
set status = 'CHECKOUT_PENDING'
where id = '97000000-0000-4000-8000-000000000002';

set local role service_role;

select results_eq(
  $$
    select was_created
    from public.place_order(
      '97000000-0000-4000-8000-000000000001',
      '00000000-0000-4000-8000-000000000001',
      '[
        {"menu_item_id":"20000000-0000-4000-8000-000000000023","quantity":1,"price":1,"options":{"chickenFlavor":"BASIC"}},
        {"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":2,"price":1}
      ]'::jsonb,
      '  첫 주문  ',
      'phase4-place-0001'
    )
  $$,
  array[true],
  'first request creates an order'
);

select is((select count(*) from public.orders where table_session_id = '97000000-0000-4000-8000-000000000001'), 1::bigint, 'one order is stored');
select is((select count(*) from public.order_items where order_id = (select id from public.orders where idempotency_key = 'phase4-place-0001')), 2::bigint, 'two sales items are stored');
select is(
  (
    select unit_price_snapshot
    from public.order_items
    where menu_item_id = '20000000-0000-4000-8000-000000000023'
      and order_id = (select id from public.orders where idempotency_key = 'phase4-place-0001')
  ),
  21400,
  'database menu price overrides untrusted client price'
);
select is(
  (
    select sum(unit_price_snapshot * quantity)::integer
    from public.order_items
    where order_id = (select id from public.orders where idempotency_key = 'phase4-place-0001')
  ),
  31400,
  'set components do not duplicate the sales amount'
);
select is(
  (select notes from public.orders where idempotency_key = 'phase4-place-0001'),
  '첫 주문',
  'order notes are normalized and retained'
);
select is(
  (select version from public.table_sessions where id = '97000000-0000-4000-8000-000000000001'),
  2,
  'placing an order increments the table-session version'
);

select results_eq(
  $$
    select was_created
    from public.place_order(
      '97000000-0000-4000-8000-000000000001',
      '00000000-0000-4000-8000-000000000001',
      '[{"menu_item_id":"20000000-0000-4000-8000-000000000029","quantity":9}]'::jsonb,
      null,
      'phase4-place-0001'
    )
  $$,
  array[false],
  'repeated order request returns the existing order'
);
select is((select count(*) from public.orders where table_session_id = '97000000-0000-4000-8000-000000000001'), 1::bigint, 'repeated request does not duplicate an order');

select results_eq(
  $$
    select fulfilled_quantity
    from public.record_order_item_fulfillment(
      (select id from public.order_items where menu_item_id = '20000000-0000-4000-8000-000000000029' and order_id = (select id from public.orders where idempotency_key = 'phase4-place-0001')),
      null,
      1::smallint,
      '00000000-0000-4000-8000-000000000001',
      'phase4-fulfill-soju-0001'
    )
  $$,
  array[1],
  'a regular order item can be partially fulfilled'
);
select results_eq(
  $$
    select was_recorded
    from public.record_order_item_fulfillment(
      (select id from public.order_items where menu_item_id = '20000000-0000-4000-8000-000000000029' and order_id = (select id from public.orders where idempotency_key = 'phase4-place-0001')),
      null,
      1::smallint,
      '00000000-0000-4000-8000-000000000001',
      'phase4-fulfill-soju-0001'
    )
  $$,
  array[false],
  'repeated fulfillment does not duplicate quantity'
);
select throws_ok(
  $$
    select *
    from public.record_order_item_fulfillment(
      (select id from public.order_items where menu_item_id = '20000000-0000-4000-8000-000000000029' and order_id = (select id from public.orders where idempotency_key = 'phase4-place-0001')),
      null,
      2::smallint,
      '00000000-0000-4000-8000-000000000001',
      'phase4-fulfill-soju-0002'
    )
  $$,
  '22023',
  'fulfillment quantity exceeds remaining quantity',
  'fulfillment cannot exceed the ordered quantity'
);

select results_eq(
  $$
    select fulfilled_quantity
    from public.record_order_item_fulfillment(
      (select id from public.order_items where menu_item_id = '20000000-0000-4000-8000-000000000023' and order_id = (select id from public.orders where idempotency_key = 'phase4-place-0001')),
      '20000000-0000-4000-8000-000000000010',
      1::smallint,
      '00000000-0000-4000-8000-000000000001',
      'phase4-fulfill-set-0001'
    )
  $$,
  array[1],
  'a set component has its own fulfillment progress'
);
select is(
  (select count(*) from public.order_items where order_id = (select id from public.orders where idempotency_key = 'phase4-place-0001')),
  2::bigint,
  'set fulfillment does not add sales order items'
);
select throws_ok(
  $$
    select *
    from public.record_order_item_fulfillment(
      (select id from public.order_items where menu_item_id = '20000000-0000-4000-8000-000000000023' and order_id = (select id from public.orders where idempotency_key = 'phase4-place-0001')),
      '20000000-0000-4000-8000-000000000001',
      1::smallint,
      '00000000-0000-4000-8000-000000000001',
      'phase4-fulfill-set-bad1'
    )
  $$,
  '22023',
  'menu item is not a component of this set',
  'an unrelated item cannot be fulfilled as a set component'
);
select throws_ok(
  $$
    select *
    from public.cancel_order(
      (select id from public.orders where idempotency_key = 'phase4-place-0001'),
      '00000000-0000-4000-8000-000000000001',
      '제공 후 취소'
    )
  $$,
  '55000',
  'fulfilled order cancellation policy is unconfirmed',
  'an order with fulfillment history is not silently cancelled'
);

select results_eq(
  $$
    select was_created
    from public.place_order(
      '97000000-0000-4000-8000-000000000001',
      '00000000-0000-4000-8000-000000000001',
      '[{"menu_item_id":"20000000-0000-4000-8000-000000000031","quantity":1}]'::jsonb,
      null,
      'phase4-place-0002'
    )
  $$,
  array[true],
  'an additional order is appended to the same session'
);
select results_eq(
  $$
    select was_cancelled
    from public.cancel_order(
      (select id from public.orders where idempotency_key = 'phase4-place-0002'),
      '00000000-0000-4000-8000-000000000001',
      '손님 요청'
    )
  $$,
  array[true],
  'an unfulfilled order can be cancelled with a reason'
);
select results_eq(
  $$
    select was_cancelled
    from public.cancel_order(
      (select id from public.orders where idempotency_key = 'phase4-place-0002'),
      '00000000-0000-4000-8000-000000000001',
      '손님 요청'
    )
  $$,
  array[false],
  'repeated cancellation is idempotent'
);
select is(
  (select unpaid_amount from public.table_overview where code = 'D01'),
  31400,
  'cancelled orders are excluded from the unpaid summary'
);
select is(
  (select version from public.table_sessions where id = '97000000-0000-4000-8000-000000000001'),
  6,
  'order, fulfillment, additional order, and cancellation increment session version'
);

select throws_ok(
  $$
    select *
    from public.place_order(
      '97000000-0000-4000-8000-000000000002',
      '00000000-0000-4000-8000-000000000001',
      '[{"menu_item_id":"20000000-0000-4000-8000-000000000031","quantity":1}]'::jsonb,
      null,
      'phase4-place-closed'
    )
  $$,
  '55000',
  'table session is not open for orders',
  'checkout-pending sessions reject new orders'
);

select throws_ok(
  $$
    select *
    from public.place_order(
      '97000000-0000-4000-8000-000000000001',
      '00000000-0000-4000-8000-000000000001',
      '[
        {"menu_item_id":"20000000-0000-4000-8000-000000000031","quantity":1},
        {"menu_item_id":"20000000-0000-4000-8000-000000000031","quantity":2}
      ]'::jsonb,
      null,
      'phase4-place-dupes'
    )
  $$,
  '22023',
  'duplicate menu item',
  'duplicate menu entries are rejected instead of double counted'
);

reset role;
select * from finish();
rollback;
