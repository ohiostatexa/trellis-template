-- This school year's roster, in the starter page's spreadsheet format (role, full_name, email, team,
-- discipled_by, co_leader, staff_status). Run it in the Supabase SQL editor, then use the results'
-- "Export → Download CSV". Edit that file for next year (graduates out, new leaders in, team changes,
-- staff changes) and load it on the starter page (/setup/) under "Starting a new school year".
with cur as (select id from public.seasons where is_current),
cgl as (
  select c.full_name as name, c.email, t.name as team, l.full_name as discipled_by, t.pairings, t.position as tpos
  from public.discipleships d
  join public.teams t on t.id = d.team_id and t.season_id = (select id from cur)
  join public.people c on c.id = d.disciple_id
  join public.people l on l.id = d.leader_id
  where d.kind = 'resource' and d.removed_on is null
),
rows as (
  select 1 as o, 0 as tpos, 'admin' as role, p.full_name, p.email, '' as team, '' as discipled_by, '' as co_leader, '' as staff_status
  from public.people p where p.is_admin
  union all
  select 2, 0, 'staff', p.full_name, p.email, '', coalesce(h.full_name, ''), '', s.status
  from public.staff s join public.people p on p.id = s.person_id
  left join public.staff_disciplers sd on sd.staff_id = s.person_id
  left join public.people h on h.id = sd.discipler_id
  where s.active
  union all
  select 3, t.position, 'rtl', p.full_name, p.email, t.name, '', '', ''
  from public.team_leads tl
  join public.teams t on t.id = tl.team_id and t.season_id = (select id from cur)
  join public.people p on p.id = tl.person_id
  union all
  select 4, cgl.tpos, 'cgl', cgl.name, cgl.email, cgl.team, cgl.discipled_by,
    coalesce((select string_agg(x, '; ') from jsonb_array_elements(cgl.pairings) pr, jsonb_array_elements_text(pr) x
              where exists (select 1 from jsonb_array_elements_text(pr) y where lower(y) = lower(cgl.name))
                and lower(x) <> lower(cgl.name)), ''), ''
  from cgl
)
select role, full_name, coalesce(email, '') as email, team, discipled_by, co_leader, staff_status
from rows order by o, tpos, team, full_name;
