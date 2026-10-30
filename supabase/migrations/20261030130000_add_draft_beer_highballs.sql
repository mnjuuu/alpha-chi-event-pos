-- New liquor menus: draft beer and highballs. Each earns 1C like other liquor.
-- They are not coin-redeemable and not liquor-coupon items (the coupon stays
-- limited to soju and beer).
insert into public.menu_items (id, sku, name, category, price, coin_earn_per_unit, coin_redeem_cost, is_active)
values
  ('20000000-0000-4000-8000-000000000037', 'ALCOHOL-DRAFT', '생맥주 600ml', 'ALCOHOL', 5900, 1, null, true),
  ('20000000-0000-4000-8000-000000000038', 'ALCOHOL-HIGHBALL', '당나발 하이볼', 'ALCOHOL', 4500, 1, null, true),
  ('20000000-0000-4000-8000-000000000039', 'ALCOHOL-HB-PEACH', '피치 하이볼', 'ALCOHOL', 5500, 1, null, true),
  ('20000000-0000-4000-8000-000000000040', 'ALCOHOL-HB-TANGERINE', '감귤 하이볼', 'ALCOHOL', 5500, 1, null, true)
on conflict (id) do update set
  sku = excluded.sku, name = excluded.name, category = excluded.category, price = excluded.price,
  coin_earn_per_unit = excluded.coin_earn_per_unit, coin_redeem_cost = excluded.coin_redeem_cost,
  is_active = true, updated_at = now();
