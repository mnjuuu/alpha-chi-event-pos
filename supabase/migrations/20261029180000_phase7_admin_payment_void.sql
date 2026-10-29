-- Administrator payment void/reprocessing for the only policy-safe case:
-- the latest general-table session with no later session on that table.
alter table public.payments
add column void_idempotency_key text unique check (
  void_idempotency_key is null or length(void_idempotency_key) between 8 and 200
);

create or replace function private.admin_void_payment(
  p_payment_id uuid,p_reason text,p_idempotency_key text
) returns table(payment_id uuid,table_session_id uuid,was_voided boolean)
language plpgsql security definer set search_path='' as $$
declare v_payment public.payments%rowtype; v_session public.table_sessions%rowtype; v_kind public.table_kind;
begin
  if not private.is_admin() then raise exception using errcode='42501',message='active administrator access is required'; end if;
  if p_payment_id is null or p_reason is null or length(btrim(p_reason)) not between 2 and 200
    or p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200 then
    raise exception using errcode='22023',message='invalid payment void request';
  end if;
  select * into v_payment from public.payments p where p.id=p_payment_id;
  if not found then raise exception using errcode='P0002',message='payment not found'; end if;
  select * into v_session from public.table_sessions ts where ts.id=v_payment.table_session_id for update;
  select * into v_payment from public.payments p where p.id=p_payment_id for update;
  if v_payment.status='VOIDED' then
    if v_payment.void_idempotency_key=p_idempotency_key then return query select v_payment.id,v_payment.table_session_id,false; return; end if;
    raise exception using errcode='55000',message='payment already voided';
  end if;
  select pt.kind into v_kind from public.physical_tables pt where pt.id=v_session.physical_table_id;
  if v_kind<>'GENERAL' then raise exception using errcode='55000',message='meeting payment void policy is unconfirmed'; end if;
  if v_session.status<>'CLOSED' then raise exception using errcode='55000',message='payment session is not closed'; end if;
  if exists(select 1 from public.table_sessions later where later.physical_table_id=v_session.physical_table_id
    and (later.opened_at>v_session.opened_at or (later.opened_at=v_session.opened_at and later.id<>v_session.id))) then
    raise exception using errcode='55000',message='later table session exists';
  end if;
  update public.payments set status='VOIDED',voided_by_auth_user_id=auth.uid(),voided_at=now(),
    void_reason=btrim(p_reason),void_idempotency_key=p_idempotency_key where id=p_payment_id;
  update public.table_sessions set status='CHECKOUT_PENDING',closed_by_staff_id=null,closed_at=null,version=version+1
  where id=v_session.id;
  insert into public.audit_logs(actor_auth_user_id,action,entity_type,entity_id,before_data,after_data)
  values(auth.uid(),'PAYMENT_VOIDED','payment',p_payment_id::text,
    jsonb_build_object('status','COMPLETED','collected_amount',v_payment.collected_amount,'table_session_id',v_session.id),
    jsonb_build_object('status','VOIDED','reason',btrim(p_reason),'table_session_status','CHECKOUT_PENDING'));
  return query select p_payment_id,v_session.id,true;
end; $$;

create function public.admin_void_payment(p_payment_id uuid,p_reason text,p_idempotency_key text)
returns table(payment_id uuid,table_session_id uuid,was_voided boolean)
language sql security invoker set search_path='' as $$
  select * from private.admin_void_payment(p_payment_id,p_reason,p_idempotency_key)
$$;

create or replace function private.link_reprocessed_payment()
returns trigger language plpgsql security invoker set search_path='' as $$
begin
  if new.corrects_payment_id is null then
    select p.id into new.corrects_payment_id from public.payments p
    where p.table_session_id=new.table_session_id and p.status='VOIDED'
    order by p.voided_at desc nulls last,p.id desc limit 1;
  end if;
  return new;
end; $$;
create trigger payments_link_reprocessed_before_insert before insert on public.payments
for each row execute function private.link_reprocessed_payment();

create or replace function public.admin_payment_void_candidates()
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare v_result jsonb;
begin
  if not private.is_admin() then raise exception using errcode='42501',message='active administrator access is required'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'paymentId',p.id,'tableSessionId',p.table_session_id,'tableLabel',pt.label,
    'grossAmount',p.gross_amount,'collectedAmount',p.collected_amount,'completedAt',p.completed_at,
    'isMeeting',pt.kind='MEETING','hasLaterSession',exists(select 1 from public.table_sessions later
      where later.physical_table_id=ts.physical_table_id and (later.opened_at>ts.opened_at or (later.opened_at=ts.opened_at and later.id<>ts.id)))
  ) order by p.completed_at desc),'[]'::jsonb) into v_result
  from (select * from public.payments where status='COMPLETED' order by completed_at desc limit 100) p
  join public.table_sessions ts on ts.id=p.table_session_id join public.physical_tables pt on pt.id=ts.physical_table_id;
  return v_result;
end; $$;

revoke all on function private.admin_void_payment(uuid,text,text) from public,anon,authenticated;
grant execute on function private.admin_void_payment(uuid,text,text) to authenticated,service_role;
revoke all on function public.admin_void_payment(uuid,text,text) from public,anon,authenticated;
revoke all on function public.admin_payment_void_candidates() from public,anon,authenticated;
grant execute on function public.admin_void_payment(uuid,text,text) to authenticated,service_role;
grant execute on function public.admin_payment_void_candidates() to authenticated,service_role;
