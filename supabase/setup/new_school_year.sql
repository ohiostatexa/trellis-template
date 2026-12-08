-- Start a new school year (each summer). Last year's teams, reports and notes stay in the database;
-- Trellis simply shows the current year. Then load the new roster with /setup/ (it makes the teams).
-- 1. Change the name and dates, 2. run in the Supabase SQL editor.

insert into public.seasons (name, starts_on, ends_on, is_current, new_profiles_since)
values ('2027-2028', '2027-07-01', '2028-06-30', false, '2027-05-10');
update public.seasons set is_current = (name = '2027-2028');

-- Next year's breaks (stats pause on these days):
-- insert into public.academic_breaks (name, starts_on, ends_on) values
--   ('Thanksgiving Break', '2027-11-24', '2027-11-28'),
--   ('Winter Break', '2027-12-18', '2028-01-09');
