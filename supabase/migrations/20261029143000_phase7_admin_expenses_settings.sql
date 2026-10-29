-- Phase 7 administrator expense ledger. Corrections are new rows; historical
-- expense rows are never deleted or overwritten.
alter table public.expenses
add column entry_kind text not null default 'ORIGINAL'
  check (entry_kind in ('ORIGINAL', 'CORRECTION', 'CANCELLATION')),
add column corrects_expense_id uuid references public.expenses(id) on delete restrict,
add column reason text check (reason is null or length(btrim(reason)) between 2 and 200),
add column idempotency_key text unique check (idempotency_key is null or length(idempotency_key) between 8 and 200),
add constraint expenses_entry_shape_check check (
  (entry_kind = 'ORIGINAL' and corrects_expense_id is null)
  or (entry_kind = 'CORRECTION' and corrects_expense_id is not null)
  or (entry_kind = 'CANCELLATION' and corrects_expense_id is not null and amount = 0)
);
create unique index expenses_one_direct_correction_idx on public.expenses(corrects_expense_id)
where corrects_expense_id is not null;
create index expenses_incurred_created_idx on public.expenses(incurred_at desc, created_at desc);

create or replace function private.effective_expense_amount()
returns integer language sql stable security invoker set search_path = '' as $$
  select coalesce(sum(e.amount), 0)::integer from public.expenses e
  where e.entry_kind <> 'CANCELLATION'
    and not exists (select 1 from public.expenses child where child.corrects_expense_id = e.id)
$$;

create or replace function public.admin_record_expense(
  p_description text, p_amount integer, p_incurred_at timestamptz, p_idempotency_key text
) returns table(expense_id uuid, was_created boolean)
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_description text; v_amount integer;
begin
  if not private.is_admin() then raise exception using errcode='42501', message='active administrator access is required'; end if;
  if p_description is null or length(btrim(p_description)) not between 2 and 200
    or p_amount is null or p_amount <= 0 or p_incurred_at is null
    or p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode='22023', message='invalid expense request';
  end if;
  select e.id,e.description,e.amount into v_id,v_description,v_amount from public.expenses e where e.idempotency_key=p_idempotency_key;
  if v_id is not null then
    if v_description<>btrim(p_description) or v_amount<>p_amount then raise exception using errcode='23505', message='idempotency key belongs to another expense'; end if;
    return query select v_id,false; return;
  end if;
  insert into public.expenses(description,amount,incurred_at,created_by_auth_user_id,entry_kind,idempotency_key)
  values(btrim(p_description),p_amount,p_incurred_at,auth.uid(),'ORIGINAL',p_idempotency_key) returning id into v_id;
  insert into public.audit_logs(actor_auth_user_id,action,entity_type,entity_id,after_data)
  values(auth.uid(),'EXPENSE_RECORDED','expense',v_id::text,jsonb_build_object('amount',p_amount,'description',btrim(p_description),'incurred_at',p_incurred_at));
  return query select v_id,true;
exception when unique_violation then
  select e.id into v_id from public.expenses e where e.idempotency_key=p_idempotency_key;
  if v_id is null then raise; end if; return query select v_id,false;
end; $$;

create or replace function public.admin_correct_expense(
  p_expense_id uuid, p_new_amount integer, p_reason text, p_idempotency_key text
) returns table(expense_id uuid, was_created boolean)
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_target public.expenses%rowtype; v_kind text;
begin
  if not private.is_admin() then raise exception using errcode='42501', message='active administrator access is required'; end if;
  if p_expense_id is null or (p_new_amount is not null and p_new_amount <= 0)
    or p_reason is null or length(btrim(p_reason)) not between 2 and 200
    or p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode='22023', message='invalid expense correction request';
  end if;
  select e.id into v_id from public.expenses e where e.idempotency_key=p_idempotency_key;
  if v_id is not null then return query select v_id,false; return; end if;
  select * into v_target from public.expenses e where e.id=p_expense_id for update;
  if not found then raise exception using errcode='P0002', message='expense not found'; end if;
  if exists(select 1 from public.expenses e where e.corrects_expense_id=p_expense_id) then
    raise exception using errcode='55000', message='expense already has a correction';
  end if;
  v_kind:=case when p_new_amount is null then 'CANCELLATION' else 'CORRECTION' end;
  insert into public.expenses(description,amount,incurred_at,created_by_auth_user_id,entry_kind,corrects_expense_id,reason,idempotency_key)
  values(v_target.description,coalesce(p_new_amount,0),v_target.incurred_at,auth.uid(),v_kind,p_expense_id,btrim(p_reason),p_idempotency_key)
  returning id into v_id;
  insert into public.audit_logs(actor_auth_user_id,action,entity_type,entity_id,before_data,after_data)
  values(auth.uid(),case when p_new_amount is null then 'EXPENSE_CANCELLED' else 'EXPENSE_CORRECTED' end,
    'expense',v_id::text,jsonb_build_object('expense_id',v_target.id,'amount',v_target.amount),
    jsonb_build_object('amount',p_new_amount,'reason',btrim(p_reason)));
  return query select v_id,true;
exception when unique_violation then
  select e.id into v_id from public.expenses e where e.idempotency_key=p_idempotency_key;
  if v_id is null then raise; end if; return query select v_id,false;
end; $$;

create or replace function public.admin_expense_settings_overview()
returns jsonb language plpgsql stable security invoker set search_path = '' as $$
declare v_result jsonb;
begin
  if not private.is_admin() then raise exception using errcode='42501', message='active administrator access is required'; end if;
  select jsonb_build_object(
    'generatedAt',now(),'effectiveExpenseAmount',private.effective_expense_amount(),
    'expenses',coalesce((select jsonb_agg(jsonb_build_object(
      'id',e.id,'description',e.description,'amount',e.amount,'incurredAt',e.incurred_at,
      'createdAt',e.created_at,'entryKind',e.entry_kind,'correctsExpenseId',e.corrects_expense_id,
      'reason',e.reason,'isEffective',e.entry_kind<>'CANCELLATION' and not exists(
        select 1 from public.expenses child where child.corrects_expense_id=e.id
      )) order by e.created_at desc) from (select * from public.expenses order by created_at desc limit 100) e),'[]'::jsonb),
    'settings',coalesce((select jsonb_agg(jsonb_build_object(
      'key',s.key,'value',s.value,'status',s.status,'updatedAt',s.updated_at
    ) order by s.key) from public.app_settings s),'[]'::jsonb)
  ) into v_result;
  return v_result;
end; $$;

revoke all on function public.admin_record_expense(text,integer,timestamptz,text) from public,anon,authenticated;
revoke all on function public.admin_correct_expense(uuid,integer,text,text) from public,anon,authenticated;
revoke all on function public.admin_expense_settings_overview() from public,anon,authenticated;
grant execute on function public.admin_record_expense(text,integer,timestamptz,text) to authenticated,service_role;
grant execute on function public.admin_correct_expense(uuid,integer,text,text) to authenticated,service_role;
grant execute on function public.admin_expense_settings_overview() to authenticated,service_role;

comment on column public.expenses.corrects_expense_id is
  'Prior immutable expense entry. A zero-amount cancellation makes the leaf ineffective.';
