-- Floor plan change: two more tables (20, 21) and a new spot for 16–21.
-- 16/18/20 go under the 5·8·11 column and 17/19/21 under the 6·9·12 column.
-- Tables 14–21 are drawn as circles, so their boxes are square on the
-- 1.1 aspect-ratio map (height = width × 1.1). Only layout values change;
-- no table is deleted, so past sessions keep pointing at the same rows.

insert into public.physical_tables (id, code, label, zone, kind, capacity, is_active, x, y, width, height)
values
  ('10000000-0000-4000-8000-000000000022', 'A05', '20', 'A', 'GENERAL', 4, true, 31, 83, 12, 13.2),
  ('10000000-0000-4000-8000-000000000023', 'A06', '21', 'A', 'GENERAL', 4, true, 46, 83, 12, 13.2)
on conflict (id) do update set
  code = excluded.code, label = excluded.label, zone = excluded.zone, kind = excluded.kind,
  capacity = excluded.capacity, is_active = true,
  x = excluded.x, y = excluded.y, width = excluded.width, height = excluded.height,
  updated_at = now();

update public.physical_tables t
set x = v.x, y = v.y, width = v.w, height = v.h, updated_at = now()
from (values
  -- 5–13: same columns, moved up to make room for three rows of round tables.
  ('C01', 31::numeric, 16::numeric, 12::numeric, 10::numeric),
  ('C02', 46, 16, 12, 10), ('C03', 61, 16, 12, 10),
  ('C04', 31, 28, 12, 10), ('C05', 46, 28, 12, 10), ('C06', 61, 28, 12, 10),
  ('C07', 31, 40, 12, 10), ('C08', 46, 40, 12, 10), ('C09', 61, 40, 12, 10),
  -- 16–21: round tables in two columns.
  ('A01', 31, 53, 12, 13.2), ('A02', 46, 53, 12, 13.2),
  ('A03', 31, 68, 12, 13.2), ('A04', 46, 68, 12, 13.2),
  ('A05', 31, 83, 12, 13.2), ('A06', 46, 83, 12, 13.2),
  -- 14–15: round tables on the right wall.
  ('B01', 84, 50, 12, 13.2), ('B02', 84, 67, 12, 13.2)
) as v(code, x, y, w, h)
where t.code = v.code;
