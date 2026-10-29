drop policy if exists "verified operators can read" on public.expenses;
drop policy if exists "verified operators can read" on public.audit_logs;

create policy "active administrators can read"
on public.expenses for select
to authenticated
using ((select private.is_admin()));

create policy "active administrators can read"
on public.audit_logs for select
to authenticated
using ((select private.is_admin()));
