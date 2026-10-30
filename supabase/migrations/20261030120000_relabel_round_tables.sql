-- Renumber the round tables. Positions stay; only display labels change.
-- Middle columns (A01–A06): 16–21 → 14–19. Right wall (B01, B02): 14, 15 → 20, 21.
update public.physical_tables t
set label = v.label, updated_at = now()
from (values
  ('A01', '14'), ('A02', '15'), ('A03', '16'), ('A04', '17'), ('A05', '18'), ('A06', '19'),
  ('B01', '20'), ('B02', '21')
) as v(code, label)
where t.code = v.code;
