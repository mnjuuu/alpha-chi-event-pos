-- Non-identifying baseline data for the dedicated Preview Supabase project.
-- This file intentionally contains no staff, administrator, credential verifier,
-- meeting guest, order, payment, or coin ledger data.
-- Apply migrations first, then this idempotent seed, and provision demo identities
-- with scripts/provision-preview-identities.mjs using secrets supplied at runtime.

begin;

insert into public.physical_tables (id, code, label, zone, kind, capacity, is_active, x, y, width, height)
values
  ('10000000-0000-4000-8000-000000000001', 'D01', '1', 'D', 'GENERAL', 4, true, 6, 8, 14, 10),
  ('10000000-0000-4000-8000-000000000002', 'D02', '2', 'D', 'GENERAL', 4, true, 6, 21, 14, 10),
  ('10000000-0000-4000-8000-000000000003', 'D03', '3', 'D', 'GENERAL', 4, true, 6, 34, 14, 10),
  ('10000000-0000-4000-8000-000000000004', 'D04', '4', 'D', 'GENERAL', 4, true, 6, 47, 14, 10),
  ('10000000-0000-4000-8000-000000000005', 'M02', 'M02', 'MEETING', 'MEETING', 8, true, 5, 65, 16, 13),
  ('10000000-0000-4000-8000-000000000006', 'M01', 'M01', 'MEETING', 'MEETING', 8, true, 5, 80, 16, 13),
  ('10000000-0000-4000-8000-000000000007', 'C01', '5', 'C', 'GENERAL', 4, true, 31, 16, 12, 10),
  ('10000000-0000-4000-8000-000000000008', 'C02', '6', 'C', 'GENERAL', 4, true, 46, 16, 12, 10),
  ('10000000-0000-4000-8000-000000000009', 'C03', '7', 'C', 'GENERAL', 4, true, 61, 16, 12, 10),
  ('10000000-0000-4000-8000-000000000010', 'C04', '8', 'C', 'GENERAL', 4, true, 31, 28, 12, 10),
  ('10000000-0000-4000-8000-000000000011', 'C05', '9', 'C', 'GENERAL', 4, true, 46, 28, 12, 10),
  ('10000000-0000-4000-8000-000000000012', 'C06', '10', 'C', 'GENERAL', 4, true, 61, 28, 12, 10),
  ('10000000-0000-4000-8000-000000000013', 'C07', '11', 'C', 'GENERAL', 4, true, 31, 40, 12, 10),
  ('10000000-0000-4000-8000-000000000014', 'C08', '12', 'C', 'GENERAL', 4, true, 46, 40, 12, 10),
  ('10000000-0000-4000-8000-000000000015', 'C09', '13', 'C', 'GENERAL', 4, true, 61, 40, 12, 10),
  ('10000000-0000-4000-8000-000000000016', 'A01', '14', 'A', 'GENERAL', 4, true, 31, 53, 12, 13.2),
  ('10000000-0000-4000-8000-000000000017', 'A02', '15', 'A', 'GENERAL', 4, true, 46, 53, 12, 13.2),
  ('10000000-0000-4000-8000-000000000018', 'A03', '16', 'A', 'GENERAL', 4, true, 31, 68, 12, 13.2),
  ('10000000-0000-4000-8000-000000000019', 'A04', '17', 'A', 'GENERAL', 4, true, 46, 68, 12, 13.2),
  ('10000000-0000-4000-8000-000000000020', 'B01', '20', 'B', 'GENERAL', 4, true, 84, 50, 12, 13.2),
  ('10000000-0000-4000-8000-000000000021', 'B02', '21', 'B', 'GENERAL', 4, true, 84, 67, 12, 13.2),
  ('10000000-0000-4000-8000-000000000022', 'A05', '18', 'A', 'GENERAL', 4, true, 31, 83, 12, 13.2),
  ('10000000-0000-4000-8000-000000000023', 'A06', '19', 'A', 'GENERAL', 4, true, 46, 83, 12, 13.2)
on conflict (id) do update set
  code = excluded.code,
  label = excluded.label,
  zone = excluded.zone,
  kind = excluded.kind,
  capacity = excluded.capacity,
  is_active = excluded.is_active,
  x = excluded.x,
  y = excluded.y,
  width = excluded.width,
  height = excluded.height,
  updated_at = now();

insert into public.menu_items (id, sku, name, category, price, coin_earn_per_unit, coin_redeem_cost)
values
  ('20000000-0000-4000-8000-000000000001', 'FOOD-001', '시그니처 직화불고기', 'FOOD', 11900, 1, null),
  ('20000000-0000-4000-8000-000000000002', 'FOOD-002', '직화 간장불고기', 'FOOD', 10900, 1, null),
  ('20000000-0000-4000-8000-000000000003', 'FOOD-003', '무뼈불닭발', 'FOOD', 16400, 1, null),
  ('20000000-0000-4000-8000-000000000004', 'FOOD-004', '매운치즈불닭', 'FOOD', 14900, 1, null),
  ('20000000-0000-4000-8000-000000000005', 'FOOD-005', '육회물회', 'FOOD', 16400, 1, null),
  ('20000000-0000-4000-8000-000000000006', 'FOOD-006', '당나발계란말이', 'FOOD', 10900, 1, null),
  ('20000000-0000-4000-8000-000000000007', 'FOOD-007', '로제 칼파스타', 'FOOD', 10900, 1, null),
  ('20000000-0000-4000-8000-000000000008', 'FOOD-008', '먹태&껍질', 'FOOD', 11900, 1, null),
  ('20000000-0000-4000-8000-000000000009', 'FOOD-009', '반건조 오징어', 'FOOD', 13900, 1, null),
  ('20000000-0000-4000-8000-000000000010', 'FOOD-010', '순살치킨(후라이드)', 'FOOD', 13900, 1, null),
  ('20000000-0000-4000-8000-000000000011', 'FOOD-011', '순살치킨(양념)', 'FOOD', 14900, 1, null),
  ('20000000-0000-4000-8000-000000000012', 'FOOD-012', '스위트콘감자튀김', 'FOOD', 8900, 1, null),
  ('20000000-0000-4000-8000-000000000013', 'FOOD-013', '레몬크림깐쇼새우', 'FOOD', 10900, 1, null),
  ('20000000-0000-4000-8000-000000000014', 'FOOD-014', '된장술밥', 'FOOD', 10900, 1, null),
  ('20000000-0000-4000-8000-000000000015', 'FOOD-015', '바지락칼국수', 'FOOD', 10900, 1, null),
  ('20000000-0000-4000-8000-000000000016', 'FOOD-016', '직화해물짬뽕탕', 'FOOD', 13900, 1, null),
  ('20000000-0000-4000-8000-000000000017', 'FOOD-017', '김치우동', 'FOOD', 10900, 1, null),
  ('20000000-0000-4000-8000-000000000018', 'FOOD-018', '국물계란찜', 'FOOD', 9900, 1, null),
  ('20000000-0000-4000-8000-000000000019', 'FOOD-019', '수박샤베트', 'FOOD', 8900, 1, 15),
  ('20000000-0000-4000-8000-000000000020', 'FOOD-020', '파인애플샤베트', 'FOOD', 8900, 1, 15),
  ('20000000-0000-4000-8000-000000000021', 'FOOD-021', '양푼망고빙수', 'FOOD', 8900, 1, null),
  ('20000000-0000-4000-8000-000000000022', 'FOOD-022', '양푼블루베리빙수', 'FOOD', 8900, 1, null),
  ('20000000-0000-4000-8000-000000000023', 'SET-A', 'A · 좀비의 마지막 만찬', 'SET', 21400, 3, 3),
  ('20000000-0000-4000-8000-000000000024', 'SET-B', 'B · 지옥의 불꽃 만찬', 'SET', 26300, 3, 3),
  ('20000000-0000-4000-8000-000000000025', 'SET-C', 'C · 마녀의 국물 가마솥', 'SET', 23400, 3, 3),
  ('20000000-0000-4000-8000-000000000026', 'SET-D', 'D · 악마의 유혹', 'SET', 23400, 3, 3),
  ('20000000-0000-4000-8000-000000000027', 'SET-E', 'E · 꼬마 유령의 야식', 'SET', 18900, 3, 3),
  ('20000000-0000-4000-8000-000000000028', 'SET-F', 'F · 해골의 바삭한 비밀', 'SET', 19900, 3, 3),
  ('20000000-0000-4000-8000-000000000029', 'ALCOHOL-SOJU', '소주', 'ALCOHOL', 5000, 1, 7),
  ('20000000-0000-4000-8000-000000000030', 'ALCOHOL-BEER', '맥주', 'ALCOHOL', 5000, 1, 7),
  ('20000000-0000-4000-8000-000000000031', 'DRINK-COLA', '콜라', 'DRINK', 2000, 0, 5),
  ('20000000-0000-4000-8000-000000000032', 'DRINK-CIDER', '사이다', 'DRINK', 2000, 0, 5),
  ('20000000-0000-4000-8000-000000000033', 'DRINK-FANTA', '환타', 'DRINK', 2000, 0, 5),
  ('20000000-0000-4000-8000-000000000034', 'FOOD-023', '직화양념곱창', 'FOOD', 16400, 1, null),
  ('20000000-0000-4000-8000-000000000035', 'FOOD-024', '양념벌집껍데기', 'FOOD', 10900, 1, null),
  ('20000000-0000-4000-8000-000000000036', 'FOOD-025', '직화똥집', 'FOOD', 15400, 1, null)
on conflict (id) do update set
  sku = excluded.sku,
  name = excluded.name,
  category = excluded.category,
  price = excluded.price,
  coin_earn_per_unit = excluded.coin_earn_per_unit,
  coin_redeem_cost = excluded.coin_redeem_cost,
  is_active = true,
  updated_at = now();

-- Removed from the event lineup: hidden, not deleted.
update public.menu_items set is_active = false, updated_at = now()
where sku in ('FOOD-001', 'FOOD-002');

insert into public.menu_set_components (set_menu_item_id, component_menu_item_id, quantity)
values
  ('20000000-0000-4000-8000-000000000023', '20000000-0000-4000-8000-000000000010', 1),
  ('20000000-0000-4000-8000-000000000023', '20000000-0000-4000-8000-000000000012', 1),
  ('20000000-0000-4000-8000-000000000024', '20000000-0000-4000-8000-000000000003', 1),
  ('20000000-0000-4000-8000-000000000024', '20000000-0000-4000-8000-000000000006', 1),
  ('20000000-0000-4000-8000-000000000025', '20000000-0000-4000-8000-000000000016', 1),
  ('20000000-0000-4000-8000-000000000025', '20000000-0000-4000-8000-000000000013', 1),
  ('20000000-0000-4000-8000-000000000026', '20000000-0000-4000-8000-000000000004', 1),
  ('20000000-0000-4000-8000-000000000026', '20000000-0000-4000-8000-000000000018', 1),
  ('20000000-0000-4000-8000-000000000027', '20000000-0000-4000-8000-000000000007', 1),
  ('20000000-0000-4000-8000-000000000027', '20000000-0000-4000-8000-000000000012', 1),
  ('20000000-0000-4000-8000-000000000028', '20000000-0000-4000-8000-000000000008', 1),
  ('20000000-0000-4000-8000-000000000028', '20000000-0000-4000-8000-000000000019', 1)
on conflict (set_menu_item_id, component_menu_item_id) do update set
  quantity = excluded.quantity;

insert into public.app_settings (key, value, status)
values
  ('staff_session_max_hours', '{"hours": 8}', 'CONFIRMED'),
  ('staff_login_failure_limit', '{"attempts": 5}', 'CONFIRMED'),
  ('staff_login_lock_minutes', '{"minutes": 15}', 'CONFIRMED'),
  ('member_discount_rounding', '{"mode":"FLOOR_TO_WON","percent":10,"eligible_item_type":"PAID","responsibility":"CLUB_FULL"}', 'CONFIRMED'),
  ('allow_manual_and_member_discount', '{"allowed": false}', 'UNCONFIRMED'),
  ('general_owner_share', '{"percent": 50, "basis": "GROSS_BEFORE_DISCOUNT"}', 'CONFIRMED'),
  ('meeting_settlement', '{"mode": "UNCONFIRMED"}', 'UNCONFIRMED'),
  ('coin_reward_settlement', '{"mode": "UNCONFIRMED"}', 'UNCONFIRMED'),
  ('manual_discount_settlement', '{"mode": "UNCONFIRMED"}', 'UNCONFIRMED')
on conflict (key) do update set
  value = excluded.value,
  status = excluded.status,
  updated_at = now();

commit;
