-- Handy one-liners for admins (Supabase -> SQL editor). Change the names and addresses first.

-- Let someone sign in (their first sign-in links their account):
update public.people set email = 'name@example.org' where full_name = 'First Last';

-- Make someone an admin, or not:
update public.people set is_admin = true where full_name = 'First Last';

-- Link someone to their Planning Center profile by hand (the id is in their Planning Center URL):
update public.people set pco_person_id = '123456789' where full_name = 'First Last';

-- Let someone besides the Resource Team Leader disciple one Core Group Leader (a "discipler"):
insert into public.cgl_disciplers (discipleship_id, person_id)
select d.id, h.id from public.discipleships d join public.people c on c.id = d.disciple_id, public.people h
where d.kind = 'resource' and c.full_name = 'Core Group Leader Name' and h.full_name = 'Discipler Name';

-- Add someone to staff, and who disciples them on staff:
insert into public.staff (person_id, status) select id, 'Associate' from public.people where full_name = 'New Person';
insert into public.staff_disciplers (discipler_id, staff_id)
select h.id, d.id from public.people h, public.people d where h.full_name = 'Their Discipler' and d.full_name = 'New Person';

-- Take someone off staff (they left; their history stays):
update public.staff set active = false where person_id = (select id from public.people where full_name = 'First Last');

-- Switch which school year Trellis shows:
update public.seasons set is_current = (name = '2027-2028');

-- A break (stats pause):
insert into public.academic_breaks (name, starts_on, ends_on) values ('Spring Break', '2027-03-13', '2027-03-21');

-- The last few Planning Center syncs:
select started_at, ok, error, summary from public.sync_runs order by id desc limit 5;

-- Nightly job: is it scheduled?
select jobname, schedule, active from cron.job;
