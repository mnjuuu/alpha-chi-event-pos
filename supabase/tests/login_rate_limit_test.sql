begin;
select plan(9);

select ok(
  not has_function_privilege('authenticated', 'public.staff_login_lock_status(text,text)', 'execute'),
  'authenticated clients cannot inspect login throttle state'
);
select ok(
  not has_function_privilege('authenticated', 'public.record_staff_login_failure(text,text)', 'execute'),
  'authenticated clients cannot record login failures directly'
);

set local role service_role;

select results_eq(
  $$select failure_count from public.staff_login_lock_status(repeat('a', 64), repeat('b', 64))$$,
  array[0],
  'new login bucket starts empty'
);

select public.record_staff_login_failure(repeat('a', 64), repeat('b', 64));
select public.record_staff_login_failure(repeat('a', 64), repeat('b', 64));
select public.record_staff_login_failure(repeat('a', 64), repeat('b', 64));
select public.record_staff_login_failure(repeat('a', 64), repeat('b', 64));

select results_eq(
  $$select is_locked from public.staff_login_lock_status(repeat('a', 64), repeat('b', 64))$$,
  array[false],
  'four failures do not lock the bucket'
);

select public.record_staff_login_failure(repeat('a', 64), repeat('b', 64));

select results_eq(
  $$select failure_count from public.staff_login_lock_status(repeat('a', 64), repeat('b', 64))$$,
  array[5],
  'fifth failure is recorded'
);
select results_eq(
  $$select is_locked from public.staff_login_lock_status(repeat('a', 64), repeat('b', 64))$$,
  array[true],
  'five failures lock the bucket'
);
select results_eq(
  $$select is_locked from public.staff_login_lock_status(repeat('c', 64), repeat('b', 64))$$,
  array[false],
  'another staff-code bucket on the same source is not locked'
);
select results_eq(
  $$select is_locked from public.staff_login_lock_status(repeat('a', 64), repeat('d', 64))$$,
  array[false],
  'the same staff-code bucket on another source is not locked'
);

select public.clear_staff_login_failures(repeat('a', 64), repeat('b', 64));
select results_eq(
  $$select failure_count from public.staff_login_lock_status(repeat('a', 64), repeat('b', 64))$$,
  array[0],
  'successful login clears only its bucket'
);

reset role;
select * from finish();
rollback;
