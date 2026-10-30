create or replace function public.record_fulfillment_with_coins(
  p_order_item_id uuid, p_component_menu_item_id uuid, p_quantity smallint,
  p_staff_id uuid, p_idempotency_key text
)
returns table(fulfillment_id uuid, fulfilled_quantity integer, required_quantity integer, was_recorded boolean, coin_delta integer)
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_fulfillment record;
  v_session_id uuid;
  v_kind public.table_kind;
  v_category public.menu_category;
  v_sku text;
  v_item_type public.order_item_type;
  v_rate integer;
  v_options jsonb;
  v_eligible integer := 0;
  v_issued integer := 0;
  v_quantity integer;
begin
  select * into v_fulfillment from public.record_order_item_fulfillment(
    p_order_item_id, p_component_menu_item_id, p_quantity, p_staff_id, p_idempotency_key
  );

  select o.table_session_id, pt.kind, mi.category, mi.sku, oi.item_type,
    oi.coin_earn_per_unit_snapshot, oi.option_snapshot
  into v_session_id, v_kind, v_category, v_sku, v_item_type, v_rate, v_options
  from public.order_items oi
  join public.orders o on o.id = oi.order_id and o.status = 'CONFIRMED'
  join public.table_sessions ts on ts.id = o.table_session_id
  join public.physical_tables pt on pt.id = ts.physical_table_id
  join public.menu_items mi on mi.id = oi.menu_item_id
  where oi.id = p_order_item_id;

  if v_session_id is null or v_kind <> 'GENERAL' or v_item_type <> 'PAID' or v_rate < 1 then
    return query select v_fulfillment.fulfillment_id, v_fulfillment.fulfilled_quantity,
      v_fulfillment.required_quantity, v_fulfillment.was_recorded, 0;
    return;
  end if;

  if v_category = 'SET' then
    select coalesce(min(component_fulfilled / msc.quantity), 0)::integer
    into v_eligible
    from public.order_items oi
    join public.menu_set_components msc on msc.set_menu_item_id = oi.menu_item_id
    join public.menu_items component on component.id = msc.component_menu_item_id
    left join lateral (
      select coalesce(sum(f.quantity), 0)::integer as component_fulfilled
      from public.order_item_fulfillments f
      where f.order_item_id = oi.id
        and f.component_menu_item_id = case
          when v_sku = 'SET-F' and component.sku = 'FOOD-019'
            then nullif(v_options ->> 'dessertMenuItemId', '')::uuid
          else msc.component_menu_item_id
        end
    ) fulfilled on true
    where oi.id = p_order_item_id;
  else
    select coalesce(sum(f.quantity), 0)::integer into v_eligible
    from public.order_item_fulfillments f
    where f.order_item_id = p_order_item_id and f.component_menu_item_id is null;
  end if;

  select coalesce(sum(ct.item_quantity), 0)::integer into v_issued
  from public.coin_transactions ct
  where ct.order_item_id = p_order_item_id and ct.transaction_type = 'EARN';
  v_quantity := v_eligible - v_issued;

  if v_quantity > 0 then
    insert into public.coin_transactions(
      table_session_id, order_item_id, transaction_type, delta, item_quantity,
      reason, idempotency_key, created_by_staff_id
    ) values (
      v_session_id, p_order_item_id, 'EARN', (v_quantity * v_rate)::smallint,
      v_quantity::smallint, '제공 완료 자동 코인 지급',
      'auto-fulfillment-' || v_fulfillment.fulfillment_id::text, p_staff_id
    ) on conflict (idempotency_key) do nothing;
  end if;
  return query select v_fulfillment.fulfillment_id, v_fulfillment.fulfilled_quantity,
    v_fulfillment.required_quantity, v_fulfillment.was_recorded, greatest(v_quantity, 0) * v_rate;
end;
$$;

revoke all on function public.record_fulfillment_with_coins(uuid,uuid,smallint,uuid,text) from public,anon,authenticated;
grant execute on function public.record_fulfillment_with_coins(uuid,uuid,smallint,uuid,text) to service_role;

create or replace view public.table_service_overview
with (security_invoker = true)
as
select t.id as physical_table_id,
  case
    when t.active_session_id is null then 'EMPTY'
    when exists (
      select 1
      from public.orders o
      join public.order_items oi on oi.order_id = o.id
      join public.menu_items mi on mi.id = oi.menu_item_id
      where o.table_session_id = t.active_session_id
        and o.status = 'CONFIRMED'
        and oi.quantity > oi.cancelled_quantity
        and (
          (mi.category <> 'SET' and coalesce((
            select sum(f.quantity) from public.order_item_fulfillments f
            where f.order_item_id = oi.id and f.component_menu_item_id is null
          ), 0) < oi.quantity - oi.cancelled_quantity)
          or
          (mi.category = 'SET' and exists (
            select 1
            from public.menu_set_components msc
            join public.menu_items component on component.id = msc.component_menu_item_id
            where msc.set_menu_item_id = oi.menu_item_id
              and coalesce((
                select sum(f.quantity) from public.order_item_fulfillments f
                where f.order_item_id = oi.id
                  and f.component_menu_item_id = case
                    when mi.sku = 'SET-F' and component.sku = 'FOOD-019'
                      then nullif(oi.option_snapshot ->> 'dessertMenuItemId', '')::uuid
                    else msc.component_menu_item_id
                  end
              ), 0) < (oi.quantity - oi.cancelled_quantity) * msc.quantity
          ))
        )
    ) then 'PENDING'
    else 'COMPLETE'
  end::text as fulfillment_status
from public.table_overview t;

revoke all on public.table_service_overview from public, anon, authenticated;
grant select on public.table_service_overview to authenticated, service_role;

create or replace function public.cancel_order_items(
  p_table_session_id uuid, p_staff_id uuid, p_items jsonb,
  p_reason_code text, p_reason_detail text, p_idempotency_key text
)
returns table(cancellation_batch_id uuid, cancelled_line_count integer, cancelled_total_quantity integer, was_created boolean)
language plpgsql security invoker set search_path = ''
as $$
declare
  v_status public.table_session_status;
  v_items jsonb;
  v_detail text := nullif(btrim(p_reason_detail), '');
  v_batch uuid;
  v_existing_session uuid;
  v_existing_staff uuid;
  v_existing_reason text;
  v_existing_detail text;
  v_existing_items jsonb;
  v_lines integer;
  v_total integer;
begin
  if p_reason_code = 'OTHER' and v_detail is null then
    raise exception using errcode = '22023', message = 'other cancellation reason detail is required';
  end if;
  if p_reason_code not in ('WRONG_MENU','ACCIDENTAL_ADD','DUPLICATE_ORDER','CUSTOMER_REQUEST','SOLD_OUT','OTHER')
    or (v_detail is not null and length(v_detail) not between 2 and 200)
    or p_idempotency_key is null or length(p_idempotency_key) not between 8 and 200
    or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) not between 1 and 50 then
    raise exception using errcode = '22023', message = 'invalid cancellation request';
  end if;
  if not exists (select 1 from public.staff where id = p_staff_id and is_active) then
    raise exception using errcode = '42501', message = 'active staff is required';
  end if;

  select jsonb_agg(jsonb_build_object('orderItemId',(x->>'orderItemId')::uuid,'quantity',(x->>'quantity')::smallint) order by x->>'orderItemId')
  into v_items from jsonb_array_elements(p_items) x;
  if v_items is null then raise exception using errcode = '22023', message = 'invalid cancellation item'; end if;

  select status into v_status from public.table_sessions where id = p_table_session_id for update;
  if v_status is null then raise exception using errcode = 'P0002', message = 'table session not found'; end if;
  if v_status <> 'OPEN' then raise exception using errcode = '55000', message = 'table session is not open for cancellation'; end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('order-item-cancel:' || p_idempotency_key, 0));
  select id,table_session_id,cancelled_by_staff_id,reason_code,reason_detail,requested_items
  into v_batch,v_existing_session,v_existing_staff,v_existing_reason,v_existing_detail,v_existing_items
  from public.order_item_cancellation_batches where idempotency_key = p_idempotency_key;
  if v_batch is not null then
    if v_existing_session <> p_table_session_id or v_existing_staff <> p_staff_id
      or v_existing_reason <> p_reason_code or v_existing_detail is distinct from v_detail
      or v_existing_items <> v_items then
      raise exception using errcode = '23505', message = 'idempotency key belongs to another cancellation request';
    end if;
    select count(*)::integer, coalesce(sum(quantity),0)::integer into v_lines,v_total
    from public.order_item_cancellations where batch_id=v_batch;
    return query select v_batch,v_lines,v_total,false; return;
  end if;

  perform 1 from public.order_items oi
  where oi.id in (select (x->>'orderItemId')::uuid from jsonb_array_elements(v_items) x)
  order by oi.id for update;

  if (select count(*) from public.order_items oi join public.orders o on o.id=oi.order_id
      where oi.id in (select (x->>'orderItemId')::uuid from jsonb_array_elements(v_items) x)
        and o.table_session_id=p_table_session_id and o.status='CONFIRMED' and oi.item_type='PAID')
      <> jsonb_array_length(v_items) then
    raise exception using errcode='22023', message='cancellation item is not an unpaid paid-menu item in this session';
  end if;

  if exists (
    with requested as (
      select (x->>'orderItemId')::uuid id,(x->>'quantity')::integer requested
      from jsonb_array_elements(v_items) x
    ), limits as (
      select oi.id, oi.quantity-oi.cancelled_quantity active, r.requested,
        case when mi.category='SET' then coalesce((
          select max(ceil(coalesce((select sum(f.quantity) from public.order_item_fulfillments f
            where f.order_item_id=oi.id and f.component_menu_item_id=case when mi.sku='SET-F' and component.sku='FOOD-019' then nullif(oi.option_snapshot->>'dessertMenuItemId','')::uuid else msc.component_menu_item_id end),0)::numeric / msc.quantity))::integer
          from public.menu_set_components msc join public.menu_items component on component.id=msc.component_menu_item_id
          where msc.set_menu_item_id=oi.menu_item_id
        ),0) else coalesce((select sum(f.quantity) from public.order_item_fulfillments f where f.order_item_id=oi.id and f.component_menu_item_id is null),0)::integer end must_keep,
        coalesce((select sum(ct.item_quantity) from public.coin_transactions ct where ct.order_item_id=oi.id and ct.transaction_type='EARN'),0)::integer earned,
        coalesce((select sum(coalesce(a.quantity,oi.quantity-oi.cancelled_quantity)) from public.benefit_allocations a join public.benefit_applications b on b.id=a.benefit_application_id where a.order_item_id=oi.id and b.revoked_at is null),0)::integer benefited
      from requested r join public.order_items oi on oi.id=r.id join public.orders o on o.id=oi.order_id join public.menu_items mi on mi.id=oi.menu_item_id
      where o.table_session_id=p_table_session_id and o.status='CONFIRMED' and oi.item_type='PAID'
    )
    select 1 from limits where requested > active-greatest(must_keep,earned,benefited)
  ) then raise exception using errcode='55000', message='cancellation quantity exceeds unfulfilled quantity'; end if;

  insert into public.order_item_cancellation_batches(table_session_id,cancelled_by_staff_id,reason_code,reason_detail,requested_items,idempotency_key)
  values(p_table_session_id,p_staff_id,p_reason_code,v_detail,v_items,p_idempotency_key) returning id into v_batch;
  insert into public.order_item_cancellations(batch_id,order_item_id,quantity,active_quantity_before,active_quantity_after)
  select v_batch,oi.id,(x->>'quantity')::smallint,(oi.quantity-oi.cancelled_quantity)::smallint,(oi.quantity-oi.cancelled_quantity-(x->>'quantity')::smallint)::smallint
  from jsonb_array_elements(v_items) x join public.order_items oi on oi.id=(x->>'orderItemId')::uuid;
  update public.order_items oi set cancelled_quantity=cancelled_quantity+(x->>'quantity')::smallint
  from jsonb_array_elements(v_items) x where oi.id=(x->>'orderItemId')::uuid;
  update public.table_sessions set version=version+1 where id=p_table_session_id;
  select count(*)::integer,coalesce(sum(quantity),0)::integer into v_lines,v_total from public.order_item_cancellations where batch_id=v_batch;
  return query select v_batch,v_lines,v_total,true;
end;
$$;

revoke all on function public.cancel_order_items(uuid,uuid,jsonb,text,text,text) from public,anon,authenticated;
grant execute on function public.cancel_order_items(uuid,uuid,jsonb,text,text,text) to service_role;
