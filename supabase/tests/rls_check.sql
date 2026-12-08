-- Row-level security check. Builds two throwaway teams (one co-led by two RTLs, who share notes), signs in as an
-- admin, each RTL, a CGL and an outsider, and runs each check as that user. It always ends by
-- raising an exception carrying the results, so everything it created is rolled back.
-- Run as the postgres role (Supabase SQL editor, or psql with the project connection string).
do $$
declare
  s uuid; t uuid; t2 uuid;
  p_l1 uuid; p_l2 uuid; p_l3 uuid; p_c1 uuid; p_c2 uuid; p_c3 uuid; p_kid uuid; p_late uuid; p_new uuid;
  p_kid2 uuid; p_kid3 uuid; p_ff uuid; dsk1 uuid; dsk2 uuid; dsk3 uuid; g1 uuid; g2 uuid; ev uuid;
  p_c4 uuid; p_kid4 uuid; dsk4 uuid;
  u_admin uuid := gen_random_uuid(); u_l1 uuid := gen_random_uuid(); u_l2 uuid := gen_random_uuid();
  u_cgl uuid := gen_random_uuid(); u_out uuid := gen_random_uuid(); u_late uuid := gen_random_uuid();
  ds1 uuid; ds2 uuid; ds3 uuid; r1 uuid; r2 uuid; r3 uuid; ci uuid; sm uuid;
  results jsonb := '[]'::jsonb;
  n int; got_n int; ok boolean; got uuid;
begin
  select id into s from public.seasons where is_current;
  insert into public.teams (season_id, slug, name) values (s, 'rls-test', 'RLS Test Team') returning id into t;
  insert into public.teams (season_id, slug, name) values (s, 'rls-other', 'Other Team') returning id into t2;

  insert into public.people (full_name, email, is_admin) values ('Test Admin', 'rls-admin@example.test', true);
  insert into public.people (full_name, email) values ('Test Lead One', 'rls-l1@example.test') returning id into p_l1;
  insert into public.people (full_name, email) values ('Test Lead Two', 'rls-l2@example.test') returning id into p_l2;
  insert into public.people (full_name) values ('Other Lead') returning id into p_l3;
  insert into public.people (full_name, email) values ('Test CGL', 'rls-cgl@example.test') returning id into p_c1;
  insert into public.people (full_name) values ('Test CGL Two') returning id into p_c2;
  insert into public.people (full_name) values ('Other CGL') returning id into p_c3;
  insert into public.people (full_name) values ('Test Student') returning id into p_kid;
  insert into public.people (full_name) values ('Late Joiner') returning id into p_late;

  -- Signing up links the account through the on_auth_user_created trigger.
  insert into auth.users (id, email, aud, role) values
    (u_admin, 'RLS-Admin@example.test', 'authenticated', 'authenticated'),
    (u_l1,    'rls-l1@example.test',    'authenticated', 'authenticated'),
    (u_l2,    'rls-l2@example.test',    'authenticated', 'authenticated'),
    (u_cgl,   'rls-cgl@example.test',   'authenticated', 'authenticated'),
    (u_out,   'rls-out@example.test',   'authenticated', 'authenticated'),
    (u_late,  'rls-late@example.test',  'authenticated', 'authenticated');
  select count(*) into n from public.people where user_id in (u_admin, u_l1, u_l2, u_cgl);
  results := results || jsonb_build_object('check', 'signup links people by email (any case)', 'pass', n = 4, 'got', n);

  insert into public.team_leads (team_id, person_id) values (t, p_l1), (t, p_l2), (t2, p_l3);
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t, 'resource', p_l1, p_c1) returning id into ds1;
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t, 'resource', p_l2, p_c2) returning id into ds2;
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t2, 'resource', p_l3, p_c3) returning id into ds3;
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t, 'core', p_c1, p_kid) returning id into dsk1;
  -- CGL two co-leads CGL one's Core Group and disciples someone; the other team's CGL disciples someone too.
  insert into public.people (full_name) values ('Co-leader Student') returning id into p_kid2;
  insert into public.people (full_name) values ('Other Student') returning id into p_kid3;
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t, 'core', p_c2, p_kid2) returning id into dsk2;
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t2, 'core', p_c3, p_kid3) returning id into dsk3;
  insert into public.disciple_meetings (discipleship_id, met_on, topic) values
    (dsk1, '2026-10-20', 'Identity in Christ'), (dsk2, '2026-10-21', 'Scriptures'), (dsk3, '2026-10-22', 'Forgiveness');
  insert into public.disciple_notes (discipleship_id, kind, body) values (dsk1, 'prayer', 'exams'), (dsk3, 'praise', 'new job');
  -- Resource Leader Reports naming the student: a check-in a month back, and old-form text before that.
  insert into public.checkins (discipleship_id, person_id, week_of, topic_type, topic) values (ds1, p_kid, '2026-09-20', 'c', 'scriptures');
  insert into public.reports (discipleship_id, week_of, legacy) values (ds1, '2026-09-13', true) returning id into got;
  insert into public.report_private (report_id, legacy_talk) values (got, 'Went through prayer with Test Student and two others');
  insert into public.reports (discipleship_id, week_of, met, jesus_count, rating) values (ds1, '2026-10-18', true, 5, 8) returning id into r1;
  insert into public.reports (discipleship_id, week_of, met, jesus_count, rating) values (ds2, '2026-10-18', true, 3, 6) returning id into r2;
  insert into public.reports (discipleship_id, week_of, met, jesus_count, rating) values (ds3, '2026-10-18', true, 4, 9) returning id into r3;
  insert into public.report_private (report_id, note, rating_why) values (r1, 'note 1', null), (r2, 'note 2', 'why 2'), (r3, 'note 3', null);
  insert into public.checkins (discipleship_id, person_id, week_of) values (ds1, p_kid, '2026-10-18') returning id into ci;
  insert into public.checkin_notes (checkin_id, note) values (ci, 'checkin note');
  insert into public.meetings (discipleship_id, met_on, topic) values (ds1, '2026-10-21', 'RTL met CGL one'), (ds2, '2026-10-21', 'RTL met CGL two');
  insert into public.visitors (team_id, group_label, week_of, visitor_count) values (t, 'Test group', '2026-10-18', 2);
  -- Planning Center Workflow cards for CGL one (this team) and the other team's CGL
  update public.people set pco_person_id = 'rls-pco-1' where id = p_c1;
  update public.people set pco_person_id = 'rls-pco-3' where id = p_c3;
  insert into public.workflow_cards (id, workflow, assignee_pco_id, person_pco_id, person_name, stage) values
    ('rls-card-1', 'new_contact', 'rls-pco-1', 'x1', 'Contact One', 'ready'),
    ('rls-card-3', 'inactive', 'rls-pco-3', 'x3', 'Contact Three', 'ready');
  -- Core Groups from Planning Center: CGLs one and two lead one together; the other team's CGL leads another.
  insert into public.core_groups (team_id, external_id, name) values (t, 'rls-grp-1', 'Test Core Group') returning id into g1;
  insert into public.core_groups (team_id, external_id, name) values (t2, 'rls-grp-2', 'Other Core Group') returning id into g2;
  insert into public.core_group_members (core_group_id, external_id, name, role) values
    (g1, 'rls-pco-1', 'Test CGL', 'leader'), (g1, 'rls-pco-2', 'Test CGL Two', 'leader'), (g1, 'rls-kid', 'Test Student', 'member'),
    (g2, 'rls-pco-3', 'Other CGL', 'leader');
  insert into public.core_group_events (core_group_id, external_id, held_on) values (g1, 'rls-ev-1', '2026-10-19') returning id into ev;
  insert into public.core_group_events (core_group_id, external_id, held_on) values (g2, 'rls-ev-2', '2026-10-19');
  insert into public.core_group_attendance (event_id, member_id, present)
    select ev, m.id, true from public.core_group_members m where m.core_group_id = g1;
  -- Across teams: CGL one also leads a group filed on the other team, and a CGL on the other team
  -- co-leads CGL one's group (a leader on a staff-led team whose group is filed on another team).
  insert into public.core_groups (team_id, external_id, name) values (t2, 'rls-grp-3', 'Filed Elsewhere') returning id into got;
  insert into public.core_group_members (core_group_id, external_id, name, role) values (got, 'rls-pco-1', 'Test CGL', 'leader');
  insert into public.people (full_name, pco_person_id) values ('Cross-team CGL', 'rls-pco-4') returning id into p_c4;
  insert into public.people (full_name) values ('Cross-team Student') returning id into p_kid4;
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t2, 'resource', p_l3, p_c4);
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t2, 'core', p_c4, p_kid4) returning id into dsk4;
  insert into public.disciple_meetings (discipleship_id, met_on, topic) values (dsk4, '2026-10-23', 'Forgiveness');
  insert into public.core_group_members (core_group_id, external_id, name, role) values (g1, 'rls-pco-4', 'Cross-team CGL', 'leader');

  -- Staff development: RTL one and RTL two are on staff; RTL one disciples RTL two; Other Lead is on staff too.
  insert into public.staff (person_id, status) values (p_l1, 'Career'), (p_l2, 'Associate'), (p_l3, 'Associate');
  insert into public.staff_disciplers (discipler_id, staff_id) values (p_l1, p_l2);
  insert into public.staff_reports (staff_id, week_of, availability, rating_why) values (p_l1, '2026-10-18', 3, null), (p_l2, '2026-10-18', 5, 'private');
  insert into public.staff_goals (staff_id, quarter, goal) values (p_l1, '2026-10-01', 'goal one'), (p_l2, '2026-10-01', 'goal two');

  -- ---------- the nightly sync (service_role) links people to Planning Center ----------
  set local role service_role;
  update public.people set pco_person_id = 'rls-pco-2' where id = p_c2;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'sync links a CGL to Planning Center', 'pass', n = 1, 'got', n);
  reset role;

  -- ---------- RTL one (leads CGL one; co-leads the team with RTL two) ----------
  perform set_config('request.jwt.claims', json_build_object('sub', u_l1, 'role', 'authenticated', 'email', 'rls-l1@example.test')::text, true);
  perform set_config('request.jwt.claim.sub', u_l1::text, true);
  set local role authenticated;
  select count(*) into n from public.reports where discipleship_id in (ds1, ds2, ds3) and week_of = '2026-10-18';
  results := results || jsonb_build_object('check', 'RTL sees own team''s reports, not other team''s', 'pass', n = 2, 'got', n);
  select count(*) into n from public.report_private where report_id = r2;
  results := results || jsonb_build_object('check', 'RTL reads co-leader''s notes', 'pass', n = 1, 'got', n);
  select count(*) into n from public.report_private where report_id = r3;
  results := results || jsonb_build_object('check', 'RTL cannot read another team''s notes', 'pass', n = 0, 'got', n);
  select count(*) into n from public.checkin_notes;
  results := results || jsonb_build_object('check', 'RTL sees own CGL''s check-in note', 'pass', n = 1, 'got', n);
  select count(*) into n from public.teams where id in (t, t2);
  results := results || jsonb_build_object('check', 'RTL sees only own team', 'pass', n = 1, 'got', n);

  insert into public.reports (discipleship_id, week_of, met, rating) values (ds1, '2026-10-11', true, 9) returning id into got;
  insert into public.report_private (report_id, note) values (got, 'new note');
  results := results || jsonb_build_object('check', 'RTL files a report with a note', 'pass', true);
  insert into public.reports (discipleship_id, week_of, met, rating) values (ds2, '2026-10-11', true, 7);
  results := results || jsonb_build_object('check', 'RTL files report for co-leader''s CGL', 'pass', true);
  begin
    insert into public.reports (discipleship_id, week_of, rating) values (ds3, '2026-10-11', 1);
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'RTL cannot file for another team', 'pass', ok);

  update public.teams set name = 'Renamed by RTL', pairings = '[["Test CGL"]]' where id = t;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'RTL edits own team name and pairings', 'pass', n = 1, 'got', n);
  update public.teams set name = 'hijacked' where id = t2;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'RTL cannot edit another team', 'pass', n = 0, 'got', n);
  delete from public.teams where id = t;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'RTL cannot delete a team', 'pass', n = 0, 'got', n);
  begin
    insert into public.teams (season_id, slug, name) values (s, 'rtl-made', 'RTL Team');
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'RTL cannot create a team', 'pass', ok);

  -- Like the app: choose the id, insert without reading the row back (it is not on a team yet).
  p_new := gen_random_uuid();
  insert into public.people (id, full_name) values (p_new, 'New Student');
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t, 'core', p_c1, p_new);
  results := results || jsonb_build_object('check', 'RTL adds a person and a discipleship', 'pass', true);
  update public.people set full_name = 'Test CGL Two R.' where id = p_c2;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'RTL renames someone on the team', 'pass', n = 1, 'got', n);
  update public.people set full_name = 'Renamed' where id = p_c3;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'RTL cannot rename someone on another team', 'pass', n = 0, 'got', n);
  begin
    insert into public.people (full_name, email) values ('Sneaky', 'sneaky@example.test');
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'RTL cannot add a person with an email', 'pass', ok);
  begin
    update public.people set email = 'kid@example.test' where id = p_kid;
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'RTL cannot give someone sign-in access', 'pass', ok);
  begin
    update public.people set is_admin = true where id = p_l1;
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'RTL cannot make self admin', 'pass', ok);

  insert into public.visitors (team_id, group_label, week_of, visitor_count) values (t, 'Test group', '2026-10-11', 1);
  results := results || jsonb_build_object('check', 'RTL logs visitors', 'pass', true);
  begin
    insert into public.visitors (team_id, group_label, week_of, visitor_count) values (t2, 'x', '2026-10-11', 1);
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'RTL cannot log another team''s visitors', 'pass', ok);
  begin
    insert into public.team_leads (team_id, person_id) values (t2, p_l1);
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'RTL cannot join another team', 'pass', ok);
  select count(*) into n from public.workflow_cards where id in ('rls-card-1', 'rls-card-3');
  results := results || jsonb_build_object('check', 'RTL sees own CGLs'' Workflow cards only', 'pass', n = 1, 'got', n);
  begin
    update public.people set pco_person_id = 'rls-pco-3' where id = p_kid;
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'RTL can''t change a Planning Center link', 'pass', ok);
  select count(*) into n from public.disciple_notes;
  results := results || jsonb_build_object('check', 'RTL reads own team''s discipleship notes (Headlines), not other team''s', 'pass', n = 1, 'got', n);
  select count(*) into n from public.find_discipleship_profiles('Student') where kind = 'member' and ds = dsk1 and can_open;
  select count(*) into got_n from public.find_discipleship_profiles('Other Student') where ds = dsk3 and not can_open and team = 'Other Team';
  results := results || jsonb_build_object('check', 'search finds profiles anywhere, and says which this RTL may open', 'pass', n = 1 and got_n = 1, 'got', jsonb_build_array(n, got_n));
  select count(*) into n from public.find_discipleship_profiles('Test CGL') where kind = 'cgl' and ds = ds1 and can_open;
  results := results || jsonb_build_object('check', 'search finds a CGL on the RTL''s team, openable', 'pass', n = 1, 'got', n);
  update public.disciple_meetings set topic = 'changed by RTL' where discipleship_id = dsk1;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'RTL views but cannot edit a Core Member profile', 'pass', n = 0, 'got', n);
  select count(*) into n from public.disciple_meetings where discipleship_id = dsk1;
  results := results || jsonb_build_object('check', 'RTL reads the profiles of the CGLs they disciple', 'pass', n = 1, 'got', n);
  select count(*) into n from public.report_meetings(array[dsk1, dsk2, dsk3]);
  select count(*) into got_n from public.report_meetings(array[dsk1]) where (week_of = '2026-09-20' and source = 'checkin' and competency = 'scriptures')
    or (week_of = '2026-09-13' and source = 'form' and topic like 'Went through prayer%');
  results := results || jsonb_build_object('check', 'report meetings: named check-in and old-form text, not the week already logged', 'pass', n = 2 and got_n = 2, 'got', jsonb_build_array(n, got_n));

  -- staff development, as a staff member who disciples RTL two on staff
  select count(*) into n from public.staff where person_id in (p_l1, p_l2, p_l3);
  results := results || jsonb_build_object('check', 'staff sees only their own profile', 'pass', n = 1, 'got', n);
  select count(*) into n from public.staff_reports where staff_id in (p_l1, p_l2);
  results := results || jsonb_build_object('check', 'staff sees only their own staff reports (not their disciple''s)', 'pass', n = 1, 'got', n);
  select count(*) into n from public.staff_goals;
  results := results || jsonb_build_object('check', 'staff sees only their own goals', 'pass', n = 1, 'got', n);
  insert into public.staff_reports (staff_id, week_of, sabbath) values (p_l1, '2026-10-11', true);
  results := results || jsonb_build_object('check', 'staff files their own staff report', 'pass', true);
  begin
    insert into public.staff_reports (staff_id, week_of, sabbath) values (p_l2, '2026-10-11', true);
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'staff cannot file someone else''s staff report', 'pass', ok);
  update public.staff set strengths = '{Learner,Input}', enneagram = '2w3' where person_id = p_l1;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'staff fills in their own assessments', 'pass', n = 1, 'got', n);
  begin
    update public.staff set status = 'Intern' where person_id = p_l1;
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'staff cannot change their own status', 'pass', ok);
  insert into public.staff_meetings (discipler_id, staff_id, met_on, notes) values (p_l1, p_l2, '2026-10-20', 'meeting note') returning id into sm;
  results := results || jsonb_build_object('check', 'discipler logs a meeting with the staff member they disciple', 'pass', true);
  begin
    insert into public.staff_meetings (discipler_id, staff_id, met_on) values (p_l1, p_l3, '2026-10-20');
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'discipler cannot log a meeting with staff they don''t disciple', 'pass', ok);
  select count(*) into n from public.staff_students();
  select count(*) into got_n from public.staff_students() where student_id = p_c1 and kind = 'resource';
  results := results || jsonb_build_object('check', 'staff sees the CGLs they disciple, not other staff''s students', 'pass', n = 1 and got_n = 1, 'got', n);
  reset role;

  -- ---------- RTL two ----------
  perform set_config('request.jwt.claims', json_build_object('sub', u_l2, 'role', 'authenticated', 'email', 'rls-l2@example.test')::text, true);
  perform set_config('request.jwt.claim.sub', u_l2::text, true);
  set local role authenticated;
  select count(*) into n from public.report_private where report_id in (r1, r2, r3);
  results := results || jsonb_build_object('check', 'co-leader reads both CGLs'' notes, not other team''s', 'pass', n = 2, 'got', n);
  select count(*) into n from public.checkin_notes;
  results := results || jsonb_build_object('check', 'co-leader reads other CGL''s check-in note', 'pass', n = 1, 'got', n);
  update public.report_private set note = 'edited by co-leader' where report_id = r1;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'co-leader edits other CGL''s notes', 'pass', n = 1, 'got', n);
  update public.report_private set note = 'overwritten' where report_id = r3;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'co-leader cannot change another team''s notes', 'pass', n = 0, 'got', n);
  select (select count(*) from public.disciple_meetings where discipleship_id = dsk1) + (select count(*) from public.disciple_notes where discipleship_id = dsk1) into n;
  select count(*) into got_n from public.disciple_meetings where discipleship_id = dsk2;
  results := results || jsonb_build_object('check', 'co-leader RTL views every Core Member profile on the team', 'pass', n = 2 and got_n = 1, 'got', jsonb_build_array(n, got_n));
  select count(*) into n from public.disciple_meetings where discipleship_id = dsk3;
  results := results || jsonb_build_object('check', 'RTL sees no other team''s profiles', 'pass', n = 0, 'got', n);
  perform public.link_person_to_pco(p_kid2, '9000001');
  select count(*) into n from public.people where id = p_kid2 and pco_person_id = '9000001';
  results := results || jsonb_build_object('check', 'RTL links a Core Member on their team to Planning Center', 'pass', n = 1, 'got', n);

  -- staff development, as the staff member being discipled
  select count(*) into n from public.staff_meetings where id = sm;
  results := results || jsonb_build_object('check', 'discipled staff member reads their meeting log', 'pass', n = 1, 'got', n);
  update public.staff_meetings set notes = 'changed by disciple' where id = sm;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'discipled staff member cannot edit the log', 'pass', n = 0, 'got', n);
  select count(*) into n from public.staff_reports where staff_id = p_l1;
  results := results || jsonb_build_object('check', 'discipled staff member cannot read their discipler''s reports', 'pass', n = 0, 'got', n);
  select count(*) into n from public.staff_students() where staff_id = p_l1;
  results := results || jsonb_build_object('check', 'staff cannot list another staff member''s students', 'pass', n = 0, 'got', n);
  reset role;

  -- ---------- CGL one (Core Group Leader Discipleship module) ----------
  perform set_config('request.jwt.claims', json_build_object('sub', u_cgl, 'role', 'authenticated', 'email', 'rls-cgl@example.test')::text, true);
  perform set_config('request.jwt.claim.sub', u_cgl::text, true);
  set local role authenticated;
  select count(*) into n from public.teams where id in (t, t2);
  results := results || jsonb_build_object('check', 'CGL sees own Resource Team only', 'pass', n = 1, 'got', n);
  select count(*) into n from public.team_leads where team_id in (t, t2);
  select count(*) into got_n from public.people where id in (p_l1, p_l2, p_c2, p_l3, p_c3);
  results := results || jsonb_build_object('check', 'CGL sees own team''s RTLs and CGLs, not other team''s', 'pass', n = 2 and got_n = 3, 'got', jsonb_build_array(n, got_n));
  select count(*) into n from public.discipleships where kind = 'resource';
  results := results || jsonb_build_object('check', 'CGL sees every pairing on own team only', 'pass', n = 2, 'got', n);
  select (select count(*) from public.reports) + (select count(*) from public.report_private) + (select count(*) from public.checkins)
       + (select count(*) from public.checkin_notes) + (select count(*) from public.meetings where discipleship_id <> ds1) + (select count(*) from public.visitors) into n;
  results := results || jsonb_build_object('check', 'CGL sees no reports, notes, check-ins, RTL meetings or visitors', 'pass', n = 0, 'got', n);
  select count(*) into n from public.discipleships where kind = 'core' and id in (dsk1, dsk2, dsk3);
  results := results || jsonb_build_object('check', 'CGL sees own and co-leader''s disciples, not other team''s', 'pass', n = 2, 'got', n);
  select count(*) into n from public.disciple_meetings where discipleship_id in (dsk1, dsk2, dsk3);
  results := results || jsonb_build_object('check', 'CGL reads Core Group profiles'' meeting logs only', 'pass', n = 2, 'got', n);
  select count(*) into n from public.disciple_meetings where discipleship_id = dsk4;
  select count(*) into got_n from public.people where id in (p_c4, p_kid4);
  results := results || jsonb_build_object('check', 'CGL reads a co-leader''s profiles when the co-leader is on another team', 'pass', n = 1 and got_n = 2, 'got', jsonb_build_array(n, got_n));
  select count(*) into n from public.core_groups;
  results := results || jsonb_build_object('check', 'CGL sees every group they lead, including one filed on another team', 'pass', n = 2, 'got', n);
  select count(*) into n from public.teams where id = t2;
  select count(*) into got_n from public.discipleships where team_id = t2 and kind = 'resource';
  results := results || jsonb_build_object('check', 'the other team itself stays hidden', 'pass', n = 0 and got_n = 0, 'got', jsonb_build_array(n, got_n));
  select count(*) into n from public.disciple_notes;
  results := results || jsonb_build_object('check', 'CGL reads own disciples'' notes, not other team''s', 'pass', n = 1, 'got', n);
  insert into public.disciple_meetings (discipleship_id, met_on, topic) values (dsk1, '2026-10-27', 'Spiritual Habits');
  insert into public.disciple_notes (discipleship_id, kind, body) values (dsk1, 'praise', 'passed exams');
  insert into public.disciple_competencies (discipleship_id, competency, completed_on) values (dsk1, 'spiritual-habits', '2026-10-27');
  results := results || jsonb_build_object('check', 'CGL logs a meeting, a note and a competency for own disciple', 'pass', true);
  begin
    insert into public.disciple_meetings (discipleship_id, met_on) values (dsk2, '2026-10-27');
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'CGL cannot edit co-leader''s disciple profile', 'pass', ok);
  update public.disciple_meetings set topic = 'changed' where discipleship_id = dsk2;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'CGL cannot change co-leader''s meeting log', 'pass', n = 0, 'got', n);
  -- Like the app: choose the id, insert the person, then the list row.
  p_ff := gen_random_uuid();
  insert into public.people (id, full_name) values (p_ff, 'Friend Fought For');
  insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t, 'fighting_for', p_c1, p_ff);
  results := results || jsonb_build_object('check', 'CGL adds someone to their fighting-for list', 'pass', true);
  update public.people set full_name = 'Friend Fought-For' where id = p_ff;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'CGL fixes a name on their own list', 'pass', n = 1, 'got', n);
  update public.people set full_name = 'Renamed' where id = p_kid2;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'CGL cannot rename co-leader''s disciple', 'pass', n = 0, 'got', n);
  delete from public.discipleships where kind = 'fighting_for' and leader_id = p_c1 and disciple_id = p_ff;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'CGL removes someone from their own list', 'pass', n = 1, 'got', n);
  begin
    insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t, 'core', p_c2, p_kid);
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'CGL cannot change co-leader''s list', 'pass', ok);
  begin
    insert into public.discipleships (team_id, kind, leader_id, disciple_id) values (t, 'resource', p_l1, p_kid);
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'CGL cannot change the Resource Team roster', 'pass', ok);
  delete from public.discipleships where id in (ds1, dsk2, dsk1);
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'CGL cannot delete pairings, co-leader''s disciples or their own (history is kept)', 'pass', n = 0, 'got', n);
  update public.discipleships set removed_on = '2026-10-30' where id = dsk1;
  get diagnostics n = row_count;
  select count(*) into got_n from public.disciple_meetings where discipleship_id = dsk1;
  results := results || jsonb_build_object('check', 'CGL takes someone off their list; the profile stays', 'pass', n = 1 and got_n = 2, 'got', jsonb_build_array(n, got_n));
  update public.discipleships set removed_on = null where id = dsk1;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'CGL puts them back', 'pass', n = 1, 'got', n);
  begin
    update public.discipleships set disciple_id = p_kid2 where id = dsk1;
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'CGL cannot move a profile to someone else', 'pass', ok);
  update public.discipleships set removed_on = '2026-10-30' where id = dsk2;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'CGL cannot take someone off co-leader''s list', 'pass', n = 0, 'got', n);
  select count(*) into n from public.report_meetings(array[dsk1, dsk2]);
  results := results || jsonb_build_object('check', 'CGL sees report meetings for their own disciple', 'pass', n = 2, 'got', n);
  perform public.link_person_to_pco(p_kid, '9000002');
  select count(*) into n from public.people where id = p_kid and pco_person_id = '9000002';
  results := results || jsonb_build_object('check', 'CGL links their disciple to Planning Center', 'pass', n = 1, 'got', n);
  begin
    perform public.link_person_to_pco(p_kid, '9000003');
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'CGL cannot change a link once made', 'pass', ok);
  begin
    perform public.link_person_to_pco(p_new, '9000002');
    ok := false;
  exception when unique_violation then ok := true;
  end;
  results := results || jsonb_build_object('check', 'a Planning Center profile already someone else''s is refused', 'pass', ok);
  begin
    perform public.link_person_to_pco(p_l3, '9000004');
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'CGL cannot link someone not on their lists', 'pass', ok);
  select count(*) into n from public.core_group_events;
  select count(*) into got_n from public.core_group_attendance;
  results := results || jsonb_build_object('check', 'CGL sees own Core Group''s attendance only', 'pass', n = 1 and got_n = 3, 'got', jsonb_build_array(n, got_n));
  select count(*) into n from public.workflow_cards;
  results := results || jsonb_build_object('check', 'CGL sees own Workflow cards only', 'pass', n = 1, 'got', n);
  begin
    insert into public.reports (discipleship_id, week_of, rating) values (ds1, '2026-10-04', 5);
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'CGL cannot file a report', 'pass', ok);
  begin
    update public.people set email = 'kid@example.test' where id = p_kid;
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'CGL cannot give someone sign-in access', 'pass', ok);
  select count(*) into n from public.cgl_teams();
  results := results || jsonb_build_object('check', 'cgl_teams lists the CGL''s team', 'pass', n = 1, 'got', n);
  select count(*) into n from public.meetings where discipleship_id = ds1;
  results := results || jsonb_build_object('check', 'CGL reads the meeting log their RTL keeps with them', 'pass', n = 1, 'got', n);
  update public.meetings set topic = 'changed by CGL' where discipleship_id = ds1;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'CGL cannot change that log', 'pass', n = 0, 'got', n);
  select count(*) into n from public.find_discipleship_profiles('Student');
  results := results || jsonb_build_object('check', 'a CGL who isn''t staff gets no search results', 'pass', n = 0, 'got', n);
  reset role;

  -- ---------- signed in, not linked to anyone ----------
  perform set_config('request.jwt.claims', json_build_object('sub', u_out, 'role', 'authenticated', 'email', 'rls-out@example.test')::text, true);
  perform set_config('request.jwt.claim.sub', u_out::text, true);
  set local role authenticated;
  select (select count(*) from public.seasons) + (select count(*) from public.teams) + (select count(*) from public.people)
       + (select count(*) from public.reports) + (select count(*) from public.visitors)
       + (select count(*) from public.disciple_meetings) + (select count(*) from public.disciple_notes)
       + (select count(*) from public.staff) + (select count(*) from public.staff_reports)
       + (select count(*) from public.staff_meetings) + (select count(*) from public.staff_goals) into n;
  results := results || jsonb_build_object('check', 'unlinked user sees nothing', 'pass', n = 0, 'got', n);
  reset role;

  -- ---------- someone whose email an admin adds after they first signed in ----------
  update public.people set email = 'rls-late@example.test' where id = p_late;
  perform set_config('request.jwt.claims', json_build_object('sub', u_late, 'role', 'authenticated', 'email', 'rls-late@example.test')::text, true);
  perform set_config('request.jwt.claim.sub', u_late::text, true);
  set local role authenticated;
  got := public.link_me();
  results := results || jsonb_build_object('check', 'link_me links a late-added email', 'pass', got = p_late);
  reset role;

  -- ---------- admin ----------
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin, 'role', 'authenticated', 'email', 'rls-admin@example.test')::text, true);
  perform set_config('request.jwt.claim.sub', u_admin::text, true);
  set local role authenticated;
  select count(*) into n from public.report_private where report_id in (r1, r2, r3);
  results := results || jsonb_build_object('check', 'admin sees all notes', 'pass', n = 3, 'got', n);
  select count(*) into n from public.teams where id in (t, t2);
  results := results || jsonb_build_object('check', 'admin sees every team', 'pass', n = 2, 'got', n);
  select (select count(*) from public.staff where person_id in (p_l1, p_l2, p_l3))
       + (select count(*) from public.staff_meetings where id = sm) into n;
  results := results || jsonb_build_object('check', 'admin sees every staff profile and meeting log', 'pass', n = 4, 'got', n);
  select count(*) into n from public.staff_students();
  results := results || jsonb_build_object('check', 'admin lists every staff member''s students', 'pass', n = 4, 'got', n);
  update public.people set email = 'kid@example.test' where id = p_kid;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'admin gives someone access', 'pass', n = 1, 'got', n);
  insert into public.teams (season_id, slug, name) values (s, 'admin-made', 'Admin Team');
  results := results || jsonb_build_object('check', 'admin creates a team', 'pass', true);
  update public.ministry_settings set settings = '{"ministry":{"name":"Test Ministry"}}' where id = 1;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'admin saves ministry settings', 'pass', n = 1, 'got', n);
  reset role;

  -- ---------- ministry settings and issue reports ----------
  perform set_config('request.jwt.claims', json_build_object('sub', u_cgl, 'role', 'authenticated', 'email', 'rls-cgl@example.test')::text, true);
  perform set_config('request.jwt.claim.sub', u_cgl::text, true);
  set local role authenticated;
  update public.ministry_settings set settings = '{"ministry":{"name":"Hacked"}}' where id = 1;
  get diagnostics n = row_count;
  results := results || jsonb_build_object('check', 'non-admin cannot change ministry settings', 'pass', n = 0, 'got', n);
  insert into public.issue_reports (person_id, summary) values (p_c1, 'test issue');
  results := results || jsonb_build_object('check', 'signed-in user reports an issue', 'pass', true);
  begin
    insert into public.issue_reports (person_id, summary) values (p_l1, 'pretending to be someone else');
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'cannot report an issue as someone else', 'pass', ok);
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin, 'role', 'authenticated', 'email', 'rls-admin@example.test')::text, true);
  perform set_config('request.jwt.claim.sub', u_admin::text, true);
  set local role authenticated;
  select count(*) into n from public.issue_reports where summary = 'test issue';
  results := results || jsonb_build_object('check', 'admin reads issue reports', 'pass', n = 1, 'got', n);
  reset role;

  -- ---------- anonymous ----------
  set local role anon;
  select count(*) into n from public.ministry_settings;
  results := results || jsonb_build_object('check', 'anon reads ministry settings (for the sign-in page)', 'pass', n = 1, 'got', n);
  begin
    perform 1 from public.people limit 1;
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  results := results || jsonb_build_object('check', 'anon is refused', 'pass', ok);
  reset role;

  raise exception 'RLS_RESULTS % / %  %',
    (select count(*) from jsonb_array_elements(results) e where (e ->> 'pass')::boolean),
    jsonb_array_length(results), results::text;
end $$;
