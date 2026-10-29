-- Hosted projects with "RLS by default" enabled contain this postgres-owned
-- event-trigger function. Local CLI databases may not, so keep the migration
-- portable while removing only the direct Data API execution surface.
do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    execute 'revoke execute on function public.rls_auto_enable() from public, anon, authenticated';
    execute $comment$
      comment on function public.rls_auto_enable() is
        'Supabase RLS-on-create event-trigger implementation. Direct Data API execution is denied; ensure_rls remains enabled.'
    $comment$;
  end if;
end;
$$;
