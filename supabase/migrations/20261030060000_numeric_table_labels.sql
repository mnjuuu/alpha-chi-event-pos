-- Display-only renumbering. code, id, zone and map position stay the same,
-- so existing sessions, orders, URLs and exports keep working.
update public.physical_tables t
set label = v.label
from (values
  ('D01', '1'), ('D02', '2'), ('D03', '3'), ('D04', '4'),
  ('C01', '5'), ('C02', '6'), ('C03', '7'), ('C04', '8'), ('C05', '9'),
  ('C06', '10'), ('C07', '11'), ('C08', '12'), ('C09', '13'),
  ('B01', '14'), ('B02', '15'),
  ('A01', '16'), ('A02', '17'), ('A03', '18'), ('A04', '19')
) as v(code, label)
where t.code = v.code
  and t.label is distinct from v.label;
