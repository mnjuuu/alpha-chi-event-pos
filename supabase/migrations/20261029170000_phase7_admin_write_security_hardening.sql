-- Keep privileged write implementations out of the exposed public schema.
-- Public RPCs remain security-invoker entry points; each private implementation
-- also repeats the active-admin/MFA check before bypassing table RLS.

alter function public.admin_record_expense(text,integer,timestamptz,text) set schema private;
alter function public.admin_correct_expense(uuid,integer,text,text) set schema private;
alter function public.admin_apply_manual_discount(uuid,integer,text,text) set schema private;

revoke all on function private.admin_record_expense(text,integer,timestamptz,text) from public,anon,authenticated;
revoke all on function private.admin_correct_expense(uuid,integer,text,text) from public,anon,authenticated;
revoke all on function private.admin_apply_manual_discount(uuid,integer,text,text) from public,anon,authenticated;
grant execute on function private.admin_record_expense(text,integer,timestamptz,text) to authenticated,service_role;
grant execute on function private.admin_correct_expense(uuid,integer,text,text) to authenticated,service_role;
grant execute on function private.admin_apply_manual_discount(uuid,integer,text,text) to authenticated,service_role;

create function public.admin_record_expense(
  p_description text,p_amount integer,p_incurred_at timestamptz,p_idempotency_key text
) returns table(expense_id uuid,was_created boolean)
language sql security invoker set search_path='' as $$
  select * from private.admin_record_expense(p_description,p_amount,p_incurred_at,p_idempotency_key)
$$;

create function public.admin_correct_expense(
  p_expense_id uuid,p_new_amount integer,p_reason text,p_idempotency_key text
) returns table(expense_id uuid,was_created boolean)
language sql security invoker set search_path='' as $$
  select * from private.admin_correct_expense(p_expense_id,p_new_amount,p_reason,p_idempotency_key)
$$;

create function public.admin_apply_manual_discount(
  p_table_session_id uuid,p_amount integer,p_reason text,p_idempotency_key text
) returns table(benefit_application_id uuid,amount integer,was_applied boolean)
language sql security invoker set search_path='' as $$
  select * from private.admin_apply_manual_discount(p_table_session_id,p_amount,p_reason,p_idempotency_key)
$$;

revoke all on function public.admin_record_expense(text,integer,timestamptz,text) from public,anon,authenticated;
revoke all on function public.admin_correct_expense(uuid,integer,text,text) from public,anon,authenticated;
revoke all on function public.admin_apply_manual_discount(uuid,integer,text,text) from public,anon,authenticated;
grant execute on function public.admin_record_expense(text,integer,timestamptz,text) to authenticated,service_role;
grant execute on function public.admin_correct_expense(uuid,integer,text,text) to authenticated,service_role;
grant execute on function public.admin_apply_manual_discount(uuid,integer,text,text) to authenticated,service_role;

comment on function public.admin_apply_manual_discount(uuid,integer,text,text) is
  'Security-invoker Data API wrapper. Privileged implementation is private and repeats administrator authorization.';
