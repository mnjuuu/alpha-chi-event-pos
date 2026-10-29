-- Administrator manual discount. Stacking with any member benefit remains
-- blocked because that operating policy is unconfirmed.
alter table public.benefit_applications
alter column applied_by_staff_id drop not null,
add column applied_by_auth_user_id uuid references auth.users(id) on delete restrict,
add constraint benefit_applications_actor_check check (
  (applied_by_staff_id is not null)::integer + (applied_by_auth_user_id is not null)::integer = 1
);

create unique index benefit_applications_one_manual_idx
on public.benefit_applications(table_session_id)
where benefit_type='MANUAL_AMOUNT' and revoked_at is null;

create or replace function public.admin_apply_manual_discount(
  p_table_session_id uuid, p_amount integer, p_reason text, p_idempotency_key text
) returns table(benefit_application_id uuid, amount integer, was_applied boolean)
language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_existing_session uuid; v_existing_amount integer; v_status public.table_session_status;
  v_kind public.table_kind; v_gross integer;
begin
  if not private.is_admin() then raise exception using errcode='42501', message='active administrator access is required'; end if;
  if p_amount is null or p_amount <= 0 or p_reason is null or length(btrim(p_reason)) not between 2 and 200
    or p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode='22023', message='invalid manual discount request';
  end if;
  select ba.id,ba.table_session_id,ba.amount into v_id,v_existing_session,v_existing_amount
  from public.benefit_applications ba where ba.idempotency_key=p_idempotency_key;
  if v_id is not null then
    if v_existing_session<>p_table_session_id or v_existing_amount<>p_amount then
      raise exception using errcode='23505', message='idempotency key belongs to another benefit';
    end if;
    return query select v_id,v_existing_amount,false; return;
  end if;
  select ts.status,pt.kind into v_status,v_kind from public.table_sessions ts
  join public.physical_tables pt on pt.id=ts.physical_table_id where ts.id=p_table_session_id for update of ts;
  if not found then raise exception using errcode='P0002', message='table session not found'; end if;
  if v_status<>'CHECKOUT_PENDING' or v_kind<>'GENERAL' then
    raise exception using errcode='55000', message='manual discount requires general checkout pending';
  end if;
  if exists(select 1 from public.benefit_applications ba where ba.table_session_id=p_table_session_id
    and ba.revoked_at is null and ba.benefit_type in ('MEMBER_PERCENT','MEMBER_DRINK_SERVICE')) then
    raise exception using errcode='55000', message='manual discount stacking policy is unconfirmed';
  end if;
  if exists(select 1 from public.benefit_applications ba where ba.table_session_id=p_table_session_id
    and ba.revoked_at is null and ba.benefit_type='MANUAL_AMOUNT') then
    raise exception using errcode='23505', message='manual discount already applied';
  end if;
  select coalesce(sum(oi.unit_price_snapshot*(oi.quantity-oi.cancelled_quantity)),0)::integer into v_gross
  from public.orders o join public.order_items oi on oi.order_id=o.id
  where o.table_session_id=p_table_session_id and o.status='CONFIRMED' and oi.item_type='PAID';
  if p_amount>v_gross then raise exception using errcode='22023', message='manual discount exceeds gross amount'; end if;
  insert into public.benefit_applications(table_session_id,benefit_type,amount,reason,applied_by_auth_user_id,idempotency_key)
  values(p_table_session_id,'MANUAL_AMOUNT',p_amount,btrim(p_reason),auth.uid(),p_idempotency_key) returning id into v_id;
  update public.table_sessions set version=version+1 where id=p_table_session_id;
  insert into public.audit_logs(actor_auth_user_id,action,entity_type,entity_id,after_data)
  values(auth.uid(),'MANUAL_DISCOUNT_APPLIED','benefit_application',v_id::text,
    jsonb_build_object('table_session_id',p_table_session_id,'amount',p_amount,'reason',btrim(p_reason),'settlement','UNCONFIRMED'));
  return query select v_id,p_amount,true;
exception when unique_violation then
  select ba.id,ba.amount into v_id,v_existing_amount from public.benefit_applications ba where ba.idempotency_key=p_idempotency_key;
  if v_id is null then raise; end if; return query select v_id,v_existing_amount,false;
end; $$;

create or replace function public.admin_manual_discount_candidates()
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare v_result jsonb;
begin
  if not private.is_admin() then raise exception using errcode='42501', message='active administrator access is required'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'tableSessionId',ts.id,'tableLabel',pt.label,'version',ts.version,
    'grossAmount',coalesce(x.gross,0),'hasMemberBenefit',coalesce(x.has_member,false),
    'manualDiscountAmount',coalesce(x.manual_amount,0)
  ) order by pt.code),'[]'::jsonb) into v_result
  from public.table_sessions ts join public.physical_tables pt on pt.id=ts.physical_table_id
  left join lateral (
    select
      (select coalesce(sum(oi.unit_price_snapshot*(oi.quantity-oi.cancelled_quantity)),0)::integer
       from public.orders o join public.order_items oi on oi.order_id=o.id
       where o.table_session_id=ts.id and o.status='CONFIRMED' and oi.item_type='PAID') gross,
      exists(select 1 from public.benefit_applications ba where ba.table_session_id=ts.id and ba.revoked_at is null
        and ba.benefit_type in ('MEMBER_PERCENT','MEMBER_DRINK_SERVICE')) has_member,
      (select coalesce(sum(ba.amount),0)::integer from public.benefit_applications ba where ba.table_session_id=ts.id
        and ba.revoked_at is null and ba.benefit_type='MANUAL_AMOUNT') manual_amount
  ) x on true
  where ts.status='CHECKOUT_PENDING' and pt.kind='GENERAL';
  return v_result;
end; $$;

revoke all on function public.admin_apply_manual_discount(uuid,integer,text,text) from public,anon,authenticated;
revoke all on function public.admin_manual_discount_candidates() from public,anon,authenticated;
grant execute on function public.admin_apply_manual_discount(uuid,integer,text,text) to authenticated,service_role;
grant execute on function public.admin_manual_discount_candidates() to authenticated,service_role;
