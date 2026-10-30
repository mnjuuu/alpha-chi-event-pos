-- Menu lineup change for the event.
-- Removed menus are hidden (is_active = false), never deleted, so any
-- past order snapshots and reports keep pointing at a valid row.
update public.menu_items
set is_active = false, updated_at = now()
where sku in ('FOOD-001', 'FOOD-002')
  and is_active;

insert into public.menu_items (id, sku, name, category, price, coin_earn_per_unit, coin_redeem_cost, is_active)
values
  ('20000000-0000-4000-8000-000000000034', 'FOOD-023', '직화양념곱창', 'FOOD', 16400, 1, null, true),
  ('20000000-0000-4000-8000-000000000035', 'FOOD-024', '양념벌집껍데기', 'FOOD', 10900, 1, null, true),
  ('20000000-0000-4000-8000-000000000036', 'FOOD-025', '직화똥집', 'FOOD', 15400, 1, null, true)
on conflict (id) do update set
  sku = excluded.sku,
  name = excluded.name,
  category = excluded.category,
  price = excluded.price,
  coin_earn_per_unit = excluded.coin_earn_per_unit,
  coin_redeem_cost = excluded.coin_redeem_cost,
  is_active = true,
  updated_at = now();
