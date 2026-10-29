-- Bounded event exports. One administrator-authorized RPC is used per file.
create or replace function public.admin_export_rows(p_kind text)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare v_rows jsonb;
begin
  if not private.is_admin() then raise exception using errcode='42501',message='active administrator access is required'; end if;
  if p_kind='orders' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'order_id',o.id,'table_code',pt.code,'table_session_id',o.table_session_id,
      'order_status',o.status,'item_name',oi.menu_name_snapshot,'item_type',oi.item_type,
      'unit_price',oi.unit_price_snapshot,'quantity',oi.quantity,'cancelled_quantity',oi.cancelled_quantity,
      'line_amount',oi.unit_price_snapshot*(oi.quantity-oi.cancelled_quantity),
      'notes',o.notes,'created_by',s.display_name,'created_at',o.created_at,
      'cancelled_by',cs.display_name,'cancellation_reason',o.cancellation_reason,'cancelled_at',o.cancelled_at
    ) order by o.created_at,oi.id),'[]'::jsonb) into v_rows
    from public.orders o join public.order_items oi on oi.order_id=o.id
    join public.table_sessions ts on ts.id=o.table_session_id join public.physical_tables pt on pt.id=ts.physical_table_id
    join public.staff s on s.id=o.created_by_staff_id left join public.staff cs on cs.id=o.cancelled_by_staff_id;
  elsif p_kind='payments' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'payment_id',p.id,'table_code',pt.code,'table_session_id',p.table_session_id,'status',p.status,
      'gross_amount',p.gross_amount,'member_discount_amount',p.member_discount_amount,
      'manual_discount_amount',p.manual_discount_amount,'collected_amount',p.collected_amount,
      'owner_share_amount',p.owner_share_amount,'settlement_status',p.settlement_status,
      'completed_by',s.display_name,'completed_at',p.completed_at,'voided_by',ap.email,
      'voided_at',p.voided_at,'void_reason',p.void_reason,'corrects_payment_id',p.corrects_payment_id
    ) order by p.completed_at,p.id),'[]'::jsonb) into v_rows
    from public.payments p join public.table_sessions ts on ts.id=p.table_session_id
    join public.physical_tables pt on pt.id=ts.physical_table_id join public.staff s on s.id=p.completed_by_staff_id
    left join public.admin_profiles ap on ap.auth_user_id=p.voided_by_auth_user_id;
  elsif p_kind='benefits-coins' then
    with rows as (
      select ba.applied_at as occurred_at,'BENEFIT'::text record_type,ba.id record_id,pt.code table_code,
        ba.table_session_id,ba.benefit_type::text subtype,ba.amount amount,null::integer coin_delta,
        ba.reason,coalesce(s.display_name,ap.email) actor,ba.revoked_at
      from public.benefit_applications ba join public.table_sessions ts on ts.id=ba.table_session_id
      join public.physical_tables pt on pt.id=ts.physical_table_id left join public.staff s on s.id=ba.applied_by_staff_id
      left join public.admin_profiles ap on ap.auth_user_id=ba.applied_by_auth_user_id
      union all
      select ct.created_at,'COIN',ct.id,pt.code,ct.table_session_id,ct.transaction_type::text,
        null::integer,ct.delta::integer,ct.reason,s.display_name,null::timestamptz
      from public.coin_transactions ct join public.table_sessions ts on ts.id=ct.table_session_id
      join public.physical_tables pt on pt.id=ts.physical_table_id join public.staff s on s.id=ct.created_by_staff_id
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'record_type',record_type,'record_id',record_id,'table_code',table_code,'table_session_id',table_session_id,
      'subtype',subtype,'amount',amount,'coin_delta',coin_delta,'reason',reason,'actor',actor,
      'occurred_at',occurred_at,'revoked_at',revoked_at
    ) order by occurred_at,record_id),'[]'::jsonb) into v_rows from rows;
  elsif p_kind='meetings' then
    select coalesce(jsonb_agg(jsonb_build_object(
      'reservation_id',mr.id,'table_code',pt.code,'starts_at',mr.starts_at,
      'guest_display_name',mr.guest_display_name,'party_size',mr.party_size,
      'deposit_amount',mr.deposit_amount,'deposit_confirmed',mr.deposit_confirmed,'status',mr.status,
      'included_menu_reference_amount',coalesce(items.reference_amount,0),'included_menu_names',coalesce(items.names,''),
      'created_by',creator.display_name,'updated_by',updater.display_name,'created_at',mr.created_at,
      'updated_at',mr.updated_at,'closed_at',mr.closed_at
    ) order by mr.starts_at,pt.code),'[]'::jsonb) into v_rows
    from public.meeting_reservations mr join public.physical_tables pt on pt.id=mr.physical_table_id
    left join public.staff creator on creator.id=mr.created_by_staff_id left join public.staff updater on updater.id=mr.updated_by_staff_id
    left join lateral (select sum(mri.unit_price_snapshot*mri.quantity)::integer reference_amount,
      string_agg(mi.name||' x'||mri.quantity,', ' order by mri.menu_role) names
      from public.meeting_reservation_items mri join public.menu_items mi on mi.id=mri.menu_item_id
      where mri.meeting_reservation_id=mr.id) items on true;
  elsif p_kind='settlement' then
    select jsonb_build_array(jsonb_set(public.admin_settlement_overview(),'{recordedExpenses,amount}',
      to_jsonb(private.effective_expense_amount()))) into v_rows;
  else
    raise exception using errcode='22023',message='unknown export kind';
  end if;
  return v_rows;
end; $$;

revoke all on function public.admin_export_rows(text) from public,anon,authenticated;
grant execute on function public.admin_export_rows(text) to authenticated,service_role;
