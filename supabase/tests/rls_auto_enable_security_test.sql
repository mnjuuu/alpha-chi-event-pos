begin;
set local search_path = extensions, public, pg_catalog;

select plan(5);

do $setup$
begin
  if to_regprocedure('public.rls_auto_enable()') is null then
    execute $function$
      create function public.rls_auto_enable()
      returns event_trigger
      language plpgsql
      security definer
      set search_path = pg_catalog
      as $body$
      declare
        command record;
      begin
        for command in select * from pg_event_trigger_ddl_commands()
        loop
          if command.schema_name = 'public'
            and command.command_tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO') then
            execute format('alter table %s enable row level security', command.object_identity);
          end if;
        end loop;
      end;
      $body$
    $function$;
    execute $trigger$
      create event trigger ensure_rls
      on ddl_command_end
      when tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      execute function public.rls_auto_enable()
    $trigger$;
  end if;
end;
$setup$;

revoke execute on function public.rls_auto_enable() from public, anon, authenticated;

create table public._rls_auto_enable_security_probe (
  id integer primary key
);

select ok(
  (select relrowsecurity
   from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and c.relname = '_rls_auto_enable_security_probe'),
  'ensure_rls still enables RLS after API-role EXECUTE is revoked'
);

select ok(
  (select evtenabled = 'O' from pg_event_trigger where evtname = 'ensure_rls'),
  'ensure_rls remains enabled for origin sessions'
);

select ok(
  not exists (
    select 1
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    cross join lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) acl
    where n.nspname = 'public'
      and p.proname = 'rls_auto_enable'
      and acl.grantee = 0
      and acl.privilege_type = 'EXECUTE'
  ),
  'PUBLIC cannot execute rls_auto_enable directly'
);

select ok(
  not has_function_privilege('anon', 'public.rls_auto_enable()', 'execute'),
  'anon cannot execute rls_auto_enable directly'
);

select ok(
  not has_function_privilege('authenticated', 'public.rls_auto_enable()', 'execute'),
  'authenticated cannot execute rls_auto_enable directly'
);

select * from finish();
rollback;
