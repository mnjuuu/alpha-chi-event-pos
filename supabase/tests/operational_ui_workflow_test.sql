begin;
select plan(10);

insert into public.physical_tables(id,code,label,zone,kind,capacity,x,y,width,height)
values('e1000000-0000-4000-8000-000000000001','X77','운영 UI 테스트','X','GENERAL',4,1,1,10,10);
insert into public.table_sessions(id,physical_table_id,opened_by_staff_id)
values('e2000000-0000-4000-8000-000000000001','e1000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001');
insert into public.orders(id,table_session_id,idempotency_key,created_by_staff_id)
values('e3000000-0000-4000-8000-000000000001','e2000000-0000-4000-8000-000000000001','ops-ui-order','00000000-0000-4000-8000-000000000001');
insert into public.order_items(id,order_id,menu_item_id,menu_name_snapshot,unit_price_snapshot,quantity,item_type,coin_earn_per_unit_snapshot)
values('e4000000-0000-4000-8000-000000000001','e3000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','테스트 메뉴',11900,3,'PAID',1);

set local role service_role;
select lives_ok($$select * from public.record_fulfillment_with_coins('e4000000-0000-4000-8000-000000000001',null,1::smallint,'00000000-0000-4000-8000-000000000001','ops-fulfill-1')$$,'fulfillment and earned coin are recorded atomically');
select is((select sum(quantity)::integer from public.order_item_fulfillments where order_item_id='e4000000-0000-4000-8000-000000000001'),1,'one fulfilled quantity is stored');
select is((select sum(item_quantity)::integer from public.coin_transactions where order_item_id='e4000000-0000-4000-8000-000000000001' and transaction_type='EARN'),1,'one fulfilled quantity earns one coin unit');
select is((select sum(delta)::integer from public.coin_transactions where table_session_id='e2000000-0000-4000-8000-000000000001'),1,'ledger balance reflects fulfilled quantity only');
select lives_ok($$select * from public.record_fulfillment_with_coins('e4000000-0000-4000-8000-000000000001',null,1::smallint,'00000000-0000-4000-8000-000000000001','ops-fulfill-1')$$,'fulfillment retry is accepted');
select is((select count(*) from public.coin_transactions where order_item_id='e4000000-0000-4000-8000-000000000001'),1::bigint,'retry keeps one coin transaction');
select lives_ok(
  $$select * from public.cancel_order_items('e2000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','[{"orderItemId":"e4000000-0000-4000-8000-000000000001","quantity":1}]','CUSTOMER_REQUEST',null,'ops-cancel-1')$$,
  'an unfulfilled remainder can be cancelled after partial fulfillment'
);
select is((select cancelled_quantity from public.order_items where id='e4000000-0000-4000-8000-000000000001'),1::smallint,'partial cancellation remains in the original item row');
select throws_ok(
  $$select * from public.cancel_order_items('e2000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000001','[{"orderItemId":"e4000000-0000-4000-8000-000000000001","quantity":2}]','CUSTOMER_REQUEST',null,'ops-cancel-2')$$,
  '55000','cancellation quantity exceeds unfulfilled quantity','fulfilled quantity remains protected from cancellation'
);
select is((select fulfillment_status from public.table_service_overview where physical_table_id='e1000000-0000-4000-8000-000000000001'),'PENDING'::text,'remaining unfulfilled quantity keeps the table pending');

reset role;
select * from finish();
rollback;
