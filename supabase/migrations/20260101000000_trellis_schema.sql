-- Trellis: a discipleship tracker for campus ministries. The whole database in one file.
--
-- Run this once on a new, empty Supabase project (SQL editor, or `supabase db push`). It creates every
-- table, the row-level security that decides who reads and writes what, and the functions the app calls.
-- It holds no people or notes: you add those yourself (see docs/SETUP.md, "Populating Trellis").
--
-- Roles (derived, not stored in one column):
--   admin                    people.is_admin. Sees and edits everything; only admins give sign-in access.
--   Resource Team Leader     a row in team_leads. Everything on their own teams, including private notes.
--   discipler                a row in cgl_disciplers. One Core Group Leader, as their RTL would.
--   staff                    a row in staff. Their own staff profile, reports, goals and assessments.
--   Core Group Leader (CGL)  the disciple on a 'resource' discipleship this school year. Their own lists
--                            and the discipleship profiles of the people they disciple.
-- A signed-in user with no matching people row sees nothing. supabase/tests/rls_check.sql checks all of it.
--
-- Data model: seasons (school years) -> teams -> team_leads, discipleships, core_groups, visitors.
-- discipleships.kind is 'resource' (team leader -> CGL), 'core' (CGL -> someone they disciple) or
-- 'fighting_for' (CGL -> someone they are praying for and pursuing). Everyone is a row in people.
-- ministry_settings holds what admins change on the Settings page (defaults: web/ministry.js).

create extension if not exists pgcrypto with schema extensions;

--
-- PostgreSQL database dump
--



SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', 'public, extensions', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;



--
-- Name: SCHEMA public; Type: COMMENT; Schema: -; Owner: -
--



--
-- Name: can_read_notes(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_read_notes(ds uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select public.can_view_discipleship(ds)
$$;


--
-- Name: can_view_disciple(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_view_disciple(ds uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.discipleships d
    where d.id = ds and d.kind = 'core'
      and (public.is_admin() or public.disciples_profile_cgl(d.id) or public.discipler_sees(d.id) or public.cgl_sees(d.id))
  )
$$;


--
-- Name: can_view_discipleship(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_view_discipleship(ds uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select public.is_admin()
      or exists (select 1 from public.discipleships d where d.id = ds and public.leads_team(d.team_id))
      or public.disciples_cgl(ds)
$$;


--
-- Name: can_view_person(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_view_person(pid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select public.is_admin()
      or exists (select 1 from public.people p where p.id = pid and p.user_id = auth.uid())
      or exists (
        select 1 from public.discipleships d
        where (d.leader_id = pid or d.disciple_id = pid) and public.can_view_team(d.team_id)
      )
      or exists (
        select 1 from public.team_leads tl
        where tl.person_id = pid and public.can_view_team(tl.team_id)
      )
      or exists (
        select 1 from public.discipleships d
        where (d.leader_id = pid or d.disciple_id = pid) and public.discipler_sees(d.id)
      )
      or exists (
        select 1 from public.discipleships d
        where (d.leader_id = pid or d.disciple_id = pid) and public.cgl_sees(d.id)
      )
      or exists (
        select 1 from public.team_leads tl
        where tl.person_id = pid and tl.team_id in (select c.team_id from public.cgl_teams() c)
      )
$$;


--
-- Name: can_view_staff(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_view_staff(sid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select public.is_admin() or sid = public.current_person_id()
$$;


--
-- Name: can_view_team(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_view_team(t uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select public.is_admin() or public.leads_team(t)
$$;


--
-- Name: can_write_disciple(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_write_disciple(ds uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.discipleships d
    where d.id = ds and d.kind = 'core'
      and (public.is_admin()
           or (d.leader_id = public.current_person_id()
               and d.team_id in (select c.team_id from public.cgl_teams() c)))
  )
$$;


--
-- Name: can_write_discipleship(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.can_write_discipleship(ds uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select public.can_view_discipleship(ds)
$$;


--
-- Name: cgl_groups(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cgl_groups() RETURNS TABLE(core_group_id uuid)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select distinct g.id
  from public.core_groups g
  join public.teams t on t.id = g.team_id
  join public.seasons s on s.id = t.season_id and s.is_current
  join public.core_group_members m on m.core_group_id = g.id and m.role = 'leader'
  join public.people p on p.pco_person_id = m.external_id
  where p.user_id = auth.uid() and exists (select 1 from public.cgl_teams())
$$;


--
-- Name: cgl_lists_person(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cgl_lists_person(pid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.discipleships d
    where d.disciple_id = pid and d.kind in ('core', 'fighting_for')
      and d.leader_id = public.current_person_id()
      and d.team_id in (select c.team_id from public.cgl_teams() c)
  )
$$;


--
-- Name: cgl_peers(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cgl_peers() RETURNS TABLE(person_id uuid)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select public.current_person_id()
  union
  select p.id
  from public.core_group_members m
  join public.people p on p.pco_person_id = m.external_id
  where m.role = 'leader' and m.core_group_id in (select c.core_group_id from public.cgl_groups() c)
$$;


--
-- Name: cgl_sees(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cgl_sees(ds uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.discipleships d
    where d.id = ds
      and ((d.team_id in (select c.team_id from public.cgl_teams() c)
            and (d.kind = 'resource' or d.leader_id = public.current_person_id()))
           or (d.kind = 'core'
               and d.leader_id in (select x.person_id from public.cgl_peers() x)
               and d.team_id in (select t.id from public.teams t join public.seasons s on s.id = t.season_id and s.is_current)))
  )
$$;


--
-- Name: cgl_teams(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.cgl_teams() RETURNS TABLE(team_id uuid)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select distinct d.team_id
  from public.discipleships d
  join public.people p on p.id = d.disciple_id
  join public.teams t on t.id = d.team_id
  join public.seasons s on s.id = t.season_id and s.is_current
  where d.kind = 'resource' and p.user_id = auth.uid()
$$;


--
-- Name: check_sync_token(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.check_sync_token(t text) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (select 1 from vault.decrypted_secrets where name = 'trellis_sync_token' and decrypted_secret = t)
$$;


--
-- Name: current_person_id(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.current_person_id() RETURNS uuid
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select id from public.people where user_id = auth.uid()
$$;


--
-- Name: discipler_groups(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.discipler_groups() RETURNS TABLE(core_group_id uuid)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select distinct g.id
  from public.cgl_disciplers h
  join public.people p on p.id = h.person_id and p.user_id = auth.uid()
  join public.discipleships r on r.id = h.discipleship_id
  join public.people c on c.id = r.disciple_id and c.pco_person_id is not null
  join public.core_group_members m on m.external_id = c.pco_person_id and m.role = 'leader'
  join public.core_groups g on g.id = m.core_group_id
  join public.teams t on t.id = g.team_id
  join public.seasons s on s.id = t.season_id and s.is_current
$$;


--
-- Name: discipler_sees(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.discipler_sees(ds uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.cgl_disciplers h
    join public.people p on p.id = h.person_id
    join public.discipleships r on r.id = h.discipleship_id
    join public.discipleships d on d.id = ds
    where p.user_id = auth.uid()
      and (d.id = r.id or (d.team_id = r.team_id and d.kind in ('core', 'fighting_for') and d.leader_id = r.disciple_id))
  )
$$;


--
-- Name: disciples_cgl(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.disciples_cgl(ds uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.cgl_disciplers h join public.people p on p.id = h.person_id
    where h.discipleship_id = ds and p.user_id = auth.uid()
  )
$$;


--
-- Name: disciples_cgl_on(uuid, uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.disciples_cgl_on(team uuid, leader uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.cgl_disciplers h
    join public.people p on p.id = h.person_id
    join public.discipleships r on r.id = h.discipleship_id
    where p.user_id = auth.uid() and r.kind = 'resource' and r.team_id = team and r.disciple_id = leader
  )
$$;


--
-- Name: disciples_profile_cgl(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.disciples_profile_cgl(ds uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (select 1 from public.discipleships d where d.id = ds and public.leads_team(d.team_id))
$$;


--
-- Name: FUNCTION disciples_profile_cgl(ds uuid); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.disciples_profile_cgl(ds uuid) IS 'The signed-in user leads the Resource Team of this Core Member profile (co-leaders share).';


--
-- Name: disciples_staff(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.disciples_staff(sid uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (select 1 from public.staff_disciplers
                 where staff_id = sid and discipler_id = public.current_person_id())
$$;


--
-- Name: discipleships_guard(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.discipleships_guard() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
  if current_user <> 'authenticated' then
    return new;
  end if;
  if public.is_admin() or public.leads_team(old.team_id) then
    return new;
  end if;
  if new.team_id is distinct from old.team_id or new.kind is distinct from old.kind
     or new.leader_id is distinct from old.leader_id or new.disciple_id is distinct from old.disciple_id
     or new.added_on is distinct from old.added_on then
    raise exception 'Core Group Leaders can only add people to or take people off their own lists' using errcode = '42501';
  end if;
  return new;
end $$;


--
-- Name: find_discipleship_profiles(text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.find_discipleship_profiles(q text) RETURNS TABLE(kind text, ds uuid, person text, discipled_by text, team text, can_open boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  with me as (
    select public.is_admin() as admin,
           exists (select 1 from public.staff s where s.person_id = public.current_person_id() and s.active) as staff,
           public.leads_any_team() as lead
  ),
  hits as (
    select case when d.kind = 'resource' then 'cgl' else 'member' end as kind, d.id as ds,
           p.full_name as person, l.full_name as discipled_by, t.name as team,
           case when d.kind = 'resource' then public.can_view_discipleship(d.id) else public.can_view_disciple(d.id) end as can_open
    from public.discipleships d
    join public.teams t on t.id = d.team_id
    join public.seasons s on s.id = t.season_id and s.is_current
    join public.people p on p.id = d.disciple_id
    join public.people l on l.id = d.leader_id
    where d.kind in ('resource', 'core') and d.removed_on is null
      and length(btrim(coalesce(q, ''))) >= 2
      and lower(p.full_name) like '%' || lower(btrim(q)) || '%'
  )
  select h.kind, h.ds, h.person, h.discipled_by, h.team, h.can_open
  from hits h, me
  where me.admin or me.staff or me.lead
  order by h.can_open desc, h.person, h.kind
  limit 20
$$;


--
-- Name: is_admin(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.is_admin() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select coalesce((select is_admin from public.people where user_id = auth.uid()), false)
$$;


--
-- Name: leads_any_team(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.leads_any_team() RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.team_leads tl join public.people p on p.id = tl.person_id
    where p.user_id = auth.uid()
  )
$$;


--
-- Name: leads_team(uuid); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.leads_team(t uuid) RETURNS boolean
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select exists (
    select 1 from public.team_leads tl
    join public.people p on p.id = tl.person_id
    where tl.team_id = t and p.user_id = auth.uid()
  )
$$;


--
-- Name: link_auth_user(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.link_auth_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
  update public.people set user_id = new.id, updated_at = now()
  where email = lower(new.email) and user_id is null;
  return new;
end $$;


--
-- Name: link_me(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.link_me() RETURNS uuid
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  update public.people set user_id = auth.uid(), updated_at = now()
  where email = lower(auth.jwt() ->> 'email') and user_id is null
    and not exists (select 1 from public.people where user_id = auth.uid());
  select public.current_person_id();
$$;


--
-- Name: link_person_to_pco(uuid, text); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.link_person_to_pco(pid uuid, pco_id text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $_$
declare
  owner text;
begin
  if pco_id is null or pco_id !~ '^[0-9]+$' then
    raise exception 'That isn''t a Planning Center person' using errcode = '22023';
  end if;
  if not public.is_admin() then
    if not (public.cgl_lists_person(pid) or exists (
        select 1 from public.discipleships d
        where d.disciple_id = pid and d.kind in ('core', 'fighting_for') and public.leads_team(d.team_id))) then
      raise exception 'You can only link people on your own lists' using errcode = '42501';
    end if;
    if exists (select 1 from public.people p where p.id = pid and (p.pco_person_id is not null or p.is_admin or p.user_id is not null))
       or exists (select 1 from public.discipleships d where d.disciple_id = pid and d.kind = 'resource')
       or exists (select 1 from public.team_leads tl where tl.person_id = pid) then
      raise exception 'Only an admin can change this person''s Planning Center link' using errcode = '42501';
    end if;
  end if;
  select full_name into owner from public.people where pco_person_id = pco_id and id <> pid;
  if owner is not null then
    raise exception 'That Planning Center profile already belongs to % in Trellis; ask an admin to combine them', owner using errcode = '23505';
  end if;
  update public.people set pco_person_id = pco_id, updated_at = now() where id = pid;
end $_$;


--
-- Name: ministry_settings_stamp(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.ministry_settings_stamp() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
  new.updated_at := now();
  new.updated_by := public.current_person_id();
  return new;
end $$;


--
-- Name: people_guard(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.people_guard() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
  if current_user <> 'authenticated' then
    return new;
  end if;
  if public.is_admin() then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.is_admin or new.email is not null or new.user_id is not null then
      raise exception 'Only admins can give someone access to Trellis' using errcode = '42501';
    end if;
    if new.pco_person_id is not null then
      raise exception 'Only admins can link someone to Planning Center' using errcode = '42501';
    end if;
  elsif old.is_admin
     or new.is_admin is distinct from old.is_admin
     or new.email is distinct from old.email
     or new.user_id is distinct from old.user_id then
    raise exception 'Only admins can change who has access to Trellis' using errcode = '42501';
  elsif new.pco_person_id is distinct from old.pco_person_id then
    raise exception 'Only admins can link someone to Planning Center' using errcode = '42501';
  end if;
  return new;
end $$;


--
-- Name: people_keep_staff_email(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.people_keep_staff_email() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
  -- Staff sign in with the address an admin set. Background jobs (the Planning Center sync) never replace it.
  if current_user <> 'authenticated'
     and old.email is not null
     and new.email is distinct from old.email
     and exists (select 1 from public.staff s where s.person_id = old.id) then
    new.email := old.email;
  end if;
  return new;
end $$;


--
-- Name: report_meetings(uuid[]); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.report_meetings(ids uuid[]) RETURNS TABLE(discipleship_id uuid, week_of date, topic text, competency text, source text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $_$
  with k as (
    select d.id, d.team_id, d.leader_id, d.disciple_id, p.full_name
    from public.discipleships d join public.people p on p.id = d.disciple_id
    where d.id = any(ids) and d.kind = 'core' and public.can_view_disciple(d.id)
  ),
  r as (
    select k.*, rs.id as rid
    from k join public.discipleships rs on rs.team_id = k.team_id and rs.kind = 'resource' and rs.disciple_id = k.leader_id
  ),
  from_checkins as (
    select distinct on (r.id, c.week_of) r.id, c.week_of,
      coalesce(nullif(btrim(n.note), ''), case when c.topic_type = 'o' then nullif(btrim(c.topic), '') end, '') as topic,
      case when c.topic_type = 'c' then c.topic end as competency, 'checkin' as source
    from r
    join public.checkins c on c.discipleship_id = r.rid and c.person_id = r.disciple_id
    left join public.checkin_notes n on n.checkin_id = c.id
    order by r.id, c.week_of
  ),
  named as (
    -- the words to look for: the full name, and a first name of 3+ letters unique on that CGL's list
    select r.id, r.rid, lower(btrim(r.full_name)) as full_name,
      case when length(split_part(lower(btrim(r.full_name)), ' ', 1)) >= 3
            and (select count(*) from public.discipleships o join public.people op on op.id = o.disciple_id
                 where o.team_id = r.team_id and o.kind = 'core' and o.leader_id = r.leader_id
                   and split_part(lower(btrim(op.full_name)), ' ', 1) = split_part(lower(btrim(r.full_name)), ' ', 1)) = 1
           then split_part(lower(btrim(r.full_name)), ' ', 1) end as first_name
    from r
  ),
  from_form as (
    select distinct on (nm.id, rep.week_of) nm.id, rep.week_of, btrim(pr.legacy_talk) as topic,
      null::text as competency, 'form' as source
    from named nm
    join public.reports rep on rep.discipleship_id = nm.rid
    join public.report_private pr on pr.report_id = rep.id
    where nullif(btrim(pr.legacy_talk), '') is not null
      and (lower(pr.legacy_talk) ~ ('\m' || regexp_replace(nm.full_name, '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g') || '\M')
           or (nm.first_name is not null
               and lower(pr.legacy_talk) ~ ('\m' || regexp_replace(nm.first_name, '([.^$*+?()\[\]{}|\\-])', '\\\1', 'g') || '\M')))
    order by nm.id, rep.week_of
  ),
  everything as (
    select * from from_checkins
    union all
    select f.* from from_form f
    where not exists (select 1 from from_checkins c where c.id = f.id and c.week_of = f.week_of)
  )
  select e.id, e.week_of, e.topic, e.competency, e.source
  from everything e
  where not exists (
    select 1 from public.disciple_meetings m
    where m.discipleship_id = e.id and m.met_on between e.week_of - 6 and e.week_of + 6
  )
  order by e.id, e.week_of
$_$;


--
-- Name: run_pco_sync(boolean); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.run_pco_sync(dry_run boolean DEFAULT false) RETURNS bigint
    LANGUAGE sql SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name = 'trellis_project_url') || '/functions/v1/pco-sync',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-sync-token', (select decrypted_secret from vault.decrypted_secrets where name = 'trellis_sync_token')),
    body := jsonb_build_object('source', 'cron', 'dryRun', dry_run),
    timeout_milliseconds := 150000)
$$;


--
-- Name: staff_guard(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.staff_guard() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
  if current_user <> 'authenticated' then
    return new;
  end if;
  if public.is_admin() then
    return new;
  end if;
  if new.person_id is distinct from old.person_id or new.status is distinct from old.status
     or new.active is distinct from old.active or new.position is distinct from old.position then
    raise exception 'Only admins can change who is on staff' using errcode = '42501';
  end if;
  return new;
end $$;


--
-- Name: staff_reports_start(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.staff_reports_start() RETURNS date
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select min(r.week_of) from public.staff_reports r, public.seasons s
  where s.is_current and r.week_of >= s.starts_on - 6 and r.week_of <= s.ends_on
$$;


--
-- Name: staff_students(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.staff_students() RETURNS TABLE(staff_id uuid, student_id uuid, student text, kind text, team text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select d.leader_id, d.disciple_id, p.full_name, d.kind, t.name
  from public.discipleships d
  join public.teams t on t.id = d.team_id
  join public.seasons s on s.id = t.season_id and s.is_current
  join public.staff st on st.person_id = d.leader_id
  join public.people p on p.id = d.disciple_id
  where d.kind in ('resource', 'core') and d.removed_on is null
    and not exists (select 1 from public.staff o where o.person_id = d.disciple_id)
    and public.can_view_staff(d.leader_id)
  order by p.full_name
$$;


--
-- Name: staff_team_map(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.staff_team_map() RETURNS TABLE(person_id uuid, name text, apest text[], wg_genius text[], wg_competency text[], wg_frustration text[], strengths text[], enneagram text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
  select s.person_id, p.full_name, s.apest, s.wg_genius, s.wg_competency, s.wg_frustration, s.strengths, s.enneagram
  from public.staff s join public.people p on p.id = s.person_id
  where s.active
    and (public.is_admin() or exists (
      select 1 from public.staff me join public.people mp on mp.id = me.person_id
      where me.active and mp.user_id = auth.uid()))
  order by s.position, p.full_name
$$;


--
-- Name: touch_updated_at(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.touch_updated_at() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin new.updated_at = now(); return new; end $$;


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: academic_breaks; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.academic_breaks (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    starts_on date NOT NULL,
    ends_on date NOT NULL,
    CONSTRAINT academic_breaks_check CHECK ((ends_on >= starts_on))
);


--
-- Name: cgl_disciplers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.cgl_disciplers (
    discipleship_id uuid NOT NULL,
    person_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: checkin_notes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.checkin_notes (
    checkin_id uuid NOT NULL,
    note text NOT NULL
);


--
-- Name: checkins; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.checkins (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    discipleship_id uuid NOT NULL,
    person_id uuid NOT NULL,
    week_of date NOT NULL,
    topic_type text,
    topic text,
    CONSTRAINT checkins_topic_type_check CHECK ((topic_type = ANY (ARRAY['c'::text, 'o'::text]))),
    CONSTRAINT checkins_week_of_check CHECK ((EXTRACT(dow FROM week_of) = (0)::numeric))
);


--
-- Name: competency_completions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.competency_completions (
    discipleship_id uuid NOT NULL,
    competency text NOT NULL,
    completed_on date NOT NULL
);


--
-- Name: core_group_attendance; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.core_group_attendance (
    event_id uuid NOT NULL,
    member_id uuid NOT NULL,
    present boolean NOT NULL
);


--
-- Name: core_group_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.core_group_events (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    core_group_id uuid NOT NULL,
    external_id text NOT NULL,
    held_on date NOT NULL,
    visitor_count integer DEFAULT 0 NOT NULL
);


--
-- Name: core_group_members; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.core_group_members (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    core_group_id uuid NOT NULL,
    external_id text NOT NULL,
    name text NOT NULL,
    role text DEFAULT 'member'::text NOT NULL,
    CONSTRAINT core_group_members_role_check CHECK ((role = ANY (ARRAY['leader'::text, 'member'::text])))
);


--
-- Name: core_groups; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.core_groups (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    team_id uuid NOT NULL,
    external_id text NOT NULL,
    name text NOT NULL,
    meets_when text,
    leader_keys text[] DEFAULT '{}'::text[] NOT NULL,
    tags jsonb DEFAULT '[]'::jsonb NOT NULL
);


--
-- Name: disciple_competencies; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.disciple_competencies (
    discipleship_id uuid NOT NULL,
    competency text NOT NULL,
    completed_on date NOT NULL
);


--
-- Name: disciple_meetings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.disciple_meetings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    discipleship_id uuid NOT NULL,
    met_on date NOT NULL,
    topic text DEFAULT ''::text NOT NULL,
    logged_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: disciple_notes; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.disciple_notes (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    discipleship_id uuid NOT NULL,
    kind text NOT NULL,
    noted_on date DEFAULT CURRENT_DATE NOT NULL,
    body text NOT NULL,
    logged_by uuid DEFAULT auth.uid(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT disciple_notes_body_check CHECK ((length(btrim(body)) > 0)),
    CONSTRAINT disciple_notes_kind_check CHECK ((kind = ANY (ARRAY['prayer'::text, 'praise'::text, 'other'::text])))
);


--
-- Name: discipleships; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.discipleships (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    team_id uuid NOT NULL,
    kind text NOT NULL,
    leader_id uuid NOT NULL,
    disciple_id uuid NOT NULL,
    added_on date,
    "position" integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    removed_on date,
    CONSTRAINT discipleships_kind_check CHECK ((kind = ANY (ARRAY['resource'::text, 'core'::text, 'fighting_for'::text])))
);


--
-- Name: COLUMN discipleships.removed_on; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.discipleships.removed_on IS 'Set when a core (discipling) row is taken off the list; its profile is kept. Null while current.';


--
-- Name: issue_reports; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.issue_reports (
    id bigint NOT NULL,
    reported_at timestamp with time zone DEFAULT now() NOT NULL,
    person_id uuid NOT NULL,
    summary text NOT NULL,
    details text DEFAULT ''::text NOT NULL,
    page text DEFAULT ''::text NOT NULL,
    user_agent text DEFAULT ''::text NOT NULL,
    CONSTRAINT issue_reports_details_check CHECK ((length(details) <= 5000)),
    CONSTRAINT issue_reports_summary_check CHECK (((length(btrim(summary)) >= 1) AND (length(btrim(summary)) <= 200)))
);


--
-- Name: issue_reports_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.issue_reports ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.issue_reports_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: leader_attendance; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.leader_attendance (
    event_id text NOT NULL,
    pco_person_id text NOT NULL,
    present boolean NOT NULL
);


--
-- Name: leader_events; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.leader_events (
    external_id text NOT NULL,
    group_external_id text NOT NULL,
    group_name text NOT NULL,
    kind text NOT NULL,
    name text NOT NULL,
    held_on date NOT NULL,
    CONSTRAINT leader_events_kind_check CHECK ((kind = ANY (ARRAY['resource'::text, 'reset'::text])))
);


--
-- Name: meetings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.meetings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    discipleship_id uuid NOT NULL,
    met_on date NOT NULL,
    topic text DEFAULT ''::text NOT NULL,
    report_week date,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: milestones; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.milestones (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    occurred_on date NOT NULL,
    person_name text NOT NULL,
    kind text NOT NULL,
    event text NOT NULL,
    notes text,
    pco_person_id text,
    reported_by uuid DEFAULT auth.uid(),
    reported_by_person uuid DEFAULT public.current_person_id(),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    pco_person_name text,
    pco_synced_at timestamp with time zone,
    pco_sync_error text,
    pco_note_id text,
    pco_field_set boolean DEFAULT false NOT NULL,
    CONSTRAINT milestones_event_check CHECK ((length(btrim(event)) > 0)),
    CONSTRAINT milestones_kind_check CHECK ((kind = ANY (ARRAY['salvation'::text, 'water_baptism'::text, 'spirit_baptism'::text, 'healing'::text]))),
    CONSTRAINT milestones_person_name_check CHECK ((length(btrim(person_name)) > 0))
);


--
-- Name: ministry_settings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ministry_settings (
    id smallint DEFAULT 1 NOT NULL,
    settings jsonb DEFAULT '{}'::jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_by uuid,
    CONSTRAINT ministry_settings_id_check CHECK ((id = 1))
);


--
-- Name: pco_new_profiles; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.pco_new_profiles (
    pco_person_id text NOT NULL,
    name text NOT NULL,
    created_at timestamp with time zone NOT NULL,
    synced_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: people; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.people (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    full_name text NOT NULL,
    email text,
    user_id uuid,
    is_admin boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    pco_person_id text,
    CONSTRAINT people_email_check CHECK ((email = lower(email)))
);


--
-- Name: report_private; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.report_private (
    report_id uuid NOT NULL,
    note text,
    rating_why text,
    legacy_talk text
);


--
-- Name: reports; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.reports (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    discipleship_id uuid NOT NULL,
    week_of date NOT NULL,
    met boolean,
    topic_type text,
    topic text,
    jesus_count numeric(3,1),
    rating smallint,
    fighting_for_count integer,
    meetings_count integer,
    legacy boolean DEFAULT false NOT NULL,
    submitted_by uuid DEFAULT auth.uid(),
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    rating_missed boolean DEFAULT false NOT NULL,
    workflow_moves jsonb DEFAULT '[]'::jsonb NOT NULL,
    submitted_at timestamp with time zone,
    church boolean,
    CONSTRAINT reports_fighting_for_count_check CHECK ((fighting_for_count >= 0)),
    CONSTRAINT reports_jesus_count_check CHECK (((jesus_count >= (0)::numeric) AND (jesus_count <= (7)::numeric))),
    CONSTRAINT reports_meetings_count_check CHECK ((meetings_count >= 0)),
    CONSTRAINT reports_rating_check CHECK (((rating >= 1) AND (rating <= 10))),
    CONSTRAINT reports_topic_type_check CHECK ((topic_type = ANY (ARRAY['c'::text, 'o'::text]))),
    CONSTRAINT reports_week_of_check CHECK ((EXTRACT(dow FROM week_of) = (0)::numeric))
);


--
-- Name: seasons; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.seasons (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    starts_on date NOT NULL,
    ends_on date NOT NULL,
    is_current boolean DEFAULT false NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    new_profiles_since date,
    CONSTRAINT seasons_check CHECK ((ends_on >= starts_on))
);


--
-- Name: staff; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.staff (
    person_id uuid NOT NULL,
    status text DEFAULT 'Career'::text NOT NULL,
    active boolean DEFAULT true NOT NULL,
    "position" integer DEFAULT 0 NOT NULL,
    apest text[] DEFAULT '{}'::text[] NOT NULL,
    wg_genius text[] DEFAULT '{}'::text[] NOT NULL,
    wg_competency text[] DEFAULT '{}'::text[] NOT NULL,
    wg_frustration text[] DEFAULT '{}'::text[] NOT NULL,
    strengths text[] DEFAULT '{}'::text[] NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    enneagram text,
    CONSTRAINT staff_enneagram_check CHECK ((enneagram ~ '^[1-9](w[1-9])?$'::text)),
    CONSTRAINT staff_status_check CHECK ((length(btrim(status)) > 0))
);


--
-- Name: staff_disciplers; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.staff_disciplers (
    discipler_id uuid NOT NULL,
    staff_id uuid NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT staff_disciplers_check CHECK ((discipler_id <> staff_id))
);


--
-- Name: staff_goals; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.staff_goals (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    staff_id uuid NOT NULL,
    quarter date NOT NULL,
    kind text DEFAULT 'rock'::text NOT NULL,
    goal text NOT NULL,
    status text DEFAULT 'open'::text NOT NULL,
    note text,
    "position" integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT staff_goals_goal_check CHECK ((length(btrim(goal)) > 0)),
    CONSTRAINT staff_goals_kind_check CHECK ((kind = ANY (ARRAY['rock'::text, 'personal'::text]))),
    CONSTRAINT staff_goals_quarter_check CHECK (((EXTRACT(day FROM quarter) = (1)::numeric) AND (EXTRACT(month FROM quarter) = ANY (ARRAY[(1)::numeric, (4)::numeric, (7)::numeric, (10)::numeric])))),
    CONSTRAINT staff_goals_status_check CHECK ((status = ANY (ARRAY['open'::text, 'done'::text, 'partial'::text, 'missed'::text])))
);


--
-- Name: staff_meetings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.staff_meetings (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    discipler_id uuid NOT NULL,
    staff_id uuid NOT NULL,
    met_on date NOT NULL,
    notes text DEFAULT ''::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: staff_reports; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.staff_reports (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    staff_id uuid NOT NULL,
    week_of date NOT NULL,
    cohort_event boolean,
    touch boolean,
    sabbath boolean,
    jesus_days smallint,
    availability smallint,
    rating smallint,
    rating_missed boolean DEFAULT false NOT NULL,
    rating_why text,
    legacy boolean DEFAULT false NOT NULL,
    submitted_at timestamp with time zone,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    church boolean,
    CONSTRAINT staff_reports_availability_check CHECK (((availability >= 1) AND (availability <= 5))),
    CONSTRAINT staff_reports_jesus_days_check CHECK (((jesus_days >= 0) AND (jesus_days <= 7))),
    CONSTRAINT staff_reports_rating_check CHECK (((rating >= 1) AND (rating <= 10))),
    CONSTRAINT staff_reports_week_of_check CHECK ((EXTRACT(dow FROM week_of) = (0)::numeric))
);


--
-- Name: sync_runs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.sync_runs (
    id bigint NOT NULL,
    source text NOT NULL,
    dry_run boolean DEFAULT false NOT NULL,
    started_at timestamp with time zone DEFAULT now() NOT NULL,
    finished_at timestamp with time zone,
    ok boolean,
    summary jsonb,
    error text,
    job text DEFAULT 'pco'::text NOT NULL,
    CONSTRAINT sync_runs_job_check CHECK ((job = 'pco'::text))
);


--
-- Name: sync_runs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

ALTER TABLE public.sync_runs ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.sync_runs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: team_functions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.team_functions (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    name text NOT NULL,
    kind text DEFAULT 'function'::text NOT NULL,
    members uuid[] DEFAULT '{}'::uuid[] NOT NULL,
    "position" integer DEFAULT 0 NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT team_functions_kind_check CHECK ((kind = ANY (ARRAY['function'::text, 'vi'::text]))),
    CONSTRAINT team_functions_name_check CHECK ((length(TRIM(BOTH FROM name)) > 0))
);


--
-- Name: team_leads; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.team_leads (
    team_id uuid NOT NULL,
    person_id uuid NOT NULL,
    "position" integer DEFAULT 0 NOT NULL
);


--
-- Name: teams; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.teams (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    season_id uuid NOT NULL,
    slug text NOT NULL,
    name text NOT NULL,
    color_key text DEFAULT 'green'::text NOT NULL,
    is_direct boolean DEFAULT false NOT NULL,
    pairings jsonb DEFAULT '[]'::jsonb NOT NULL,
    "position" integer DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT teams_color_key_check CHECK ((color_key = ANY (ARRAY['green'::text, 'navy'::text, 'gold'::text, 'purple'::text, 'rose'::text, 'teal'::text])))
);


--
-- Name: visitors; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.visitors (
    id uuid DEFAULT gen_random_uuid() NOT NULL,
    team_id uuid NOT NULL,
    group_label text NOT NULL,
    week_of date NOT NULL,
    met boolean DEFAULT true NOT NULL,
    visitor_count integer DEFAULT 0 NOT NULL,
    CONSTRAINT visitors_visitor_count_check CHECK ((visitor_count >= 0))
);


--
-- Name: workflow_cards; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.workflow_cards (
    id text NOT NULL,
    workflow text NOT NULL,
    assignee_pco_id text NOT NULL,
    person_pco_id text NOT NULL,
    person_name text NOT NULL,
    step_name text,
    step_number integer,
    step_count integer,
    stage text NOT NULL,
    moved_at timestamp with time zone,
    card_updated_at timestamp with time zone,
    last_change_at timestamp with time zone,
    synced_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT workflow_cards_workflow_check CHECK ((length(btrim(workflow)) > 0))
);


--
-- Name: academic_breaks academic_breaks_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.academic_breaks
    ADD CONSTRAINT academic_breaks_pkey PRIMARY KEY (id);


--
-- Name: cgl_disciplers cgl_disciplers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cgl_disciplers
    ADD CONSTRAINT cgl_disciplers_pkey PRIMARY KEY (discipleship_id, person_id);


--
-- Name: checkin_notes checkin_notes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.checkin_notes
    ADD CONSTRAINT checkin_notes_pkey PRIMARY KEY (checkin_id);


--
-- Name: checkins checkins_discipleship_id_person_id_week_of_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.checkins
    ADD CONSTRAINT checkins_discipleship_id_person_id_week_of_key UNIQUE (discipleship_id, person_id, week_of);


--
-- Name: checkins checkins_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.checkins
    ADD CONSTRAINT checkins_pkey PRIMARY KEY (id);


--
-- Name: competency_completions competency_completions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.competency_completions
    ADD CONSTRAINT competency_completions_pkey PRIMARY KEY (discipleship_id, competency);


--
-- Name: core_group_attendance core_group_attendance_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_group_attendance
    ADD CONSTRAINT core_group_attendance_pkey PRIMARY KEY (event_id, member_id);


--
-- Name: core_group_events core_group_events_core_group_id_external_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_group_events
    ADD CONSTRAINT core_group_events_core_group_id_external_id_key UNIQUE (core_group_id, external_id);


--
-- Name: core_group_events core_group_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_group_events
    ADD CONSTRAINT core_group_events_pkey PRIMARY KEY (id);


--
-- Name: core_group_members core_group_members_core_group_id_external_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_group_members
    ADD CONSTRAINT core_group_members_core_group_id_external_id_key UNIQUE (core_group_id, external_id);


--
-- Name: core_group_members core_group_members_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_group_members
    ADD CONSTRAINT core_group_members_pkey PRIMARY KEY (id);


--
-- Name: core_groups core_groups_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_groups
    ADD CONSTRAINT core_groups_pkey PRIMARY KEY (id);


--
-- Name: core_groups core_groups_team_id_external_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_groups
    ADD CONSTRAINT core_groups_team_id_external_id_key UNIQUE (team_id, external_id);


--
-- Name: disciple_competencies disciple_competencies_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.disciple_competencies
    ADD CONSTRAINT disciple_competencies_pkey PRIMARY KEY (discipleship_id, competency);


--
-- Name: disciple_meetings disciple_meetings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.disciple_meetings
    ADD CONSTRAINT disciple_meetings_pkey PRIMARY KEY (id);


--
-- Name: disciple_notes disciple_notes_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.disciple_notes
    ADD CONSTRAINT disciple_notes_pkey PRIMARY KEY (id);


--
-- Name: discipleships discipleships_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discipleships
    ADD CONSTRAINT discipleships_pkey PRIMARY KEY (id);


--
-- Name: discipleships discipleships_team_id_kind_leader_id_disciple_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discipleships
    ADD CONSTRAINT discipleships_team_id_kind_leader_id_disciple_id_key UNIQUE (team_id, kind, leader_id, disciple_id);


--
-- Name: issue_reports issue_reports_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.issue_reports
    ADD CONSTRAINT issue_reports_pkey PRIMARY KEY (id);


--
-- Name: leader_attendance leader_attendance_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.leader_attendance
    ADD CONSTRAINT leader_attendance_pkey PRIMARY KEY (event_id, pco_person_id);


--
-- Name: leader_events leader_events_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.leader_events
    ADD CONSTRAINT leader_events_pkey PRIMARY KEY (external_id);


--
-- Name: meetings meetings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.meetings
    ADD CONSTRAINT meetings_pkey PRIMARY KEY (id);


--
-- Name: milestones milestones_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.milestones
    ADD CONSTRAINT milestones_pkey PRIMARY KEY (id);


--
-- Name: ministry_settings ministry_settings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ministry_settings
    ADD CONSTRAINT ministry_settings_pkey PRIMARY KEY (id);


--
-- Name: pco_new_profiles pco_new_profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.pco_new_profiles
    ADD CONSTRAINT pco_new_profiles_pkey PRIMARY KEY (pco_person_id);


--
-- Name: people people_email_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.people
    ADD CONSTRAINT people_email_key UNIQUE (email);


--
-- Name: people people_pco_person_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.people
    ADD CONSTRAINT people_pco_person_id_key UNIQUE (pco_person_id);


--
-- Name: people people_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.people
    ADD CONSTRAINT people_pkey PRIMARY KEY (id);


--
-- Name: people people_user_id_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.people
    ADD CONSTRAINT people_user_id_key UNIQUE (user_id);


--
-- Name: report_private report_private_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.report_private
    ADD CONSTRAINT report_private_pkey PRIMARY KEY (report_id);


--
-- Name: reports reports_discipleship_id_week_of_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reports
    ADD CONSTRAINT reports_discipleship_id_week_of_key UNIQUE (discipleship_id, week_of);


--
-- Name: reports reports_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reports
    ADD CONSTRAINT reports_pkey PRIMARY KEY (id);


--
-- Name: seasons seasons_name_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.seasons
    ADD CONSTRAINT seasons_name_key UNIQUE (name);


--
-- Name: seasons seasons_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.seasons
    ADD CONSTRAINT seasons_pkey PRIMARY KEY (id);


--
-- Name: staff_disciplers staff_disciplers_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_disciplers
    ADD CONSTRAINT staff_disciplers_pkey PRIMARY KEY (discipler_id, staff_id);


--
-- Name: staff_goals staff_goals_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_goals
    ADD CONSTRAINT staff_goals_pkey PRIMARY KEY (id);


--
-- Name: staff_meetings staff_meetings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_meetings
    ADD CONSTRAINT staff_meetings_pkey PRIMARY KEY (id);


--
-- Name: staff staff_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff
    ADD CONSTRAINT staff_pkey PRIMARY KEY (person_id);


--
-- Name: staff_reports staff_reports_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_reports
    ADD CONSTRAINT staff_reports_pkey PRIMARY KEY (id);


--
-- Name: staff_reports staff_reports_staff_id_week_of_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_reports
    ADD CONSTRAINT staff_reports_staff_id_week_of_key UNIQUE (staff_id, week_of);


--
-- Name: sync_runs sync_runs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.sync_runs
    ADD CONSTRAINT sync_runs_pkey PRIMARY KEY (id);


--
-- Name: team_functions team_functions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.team_functions
    ADD CONSTRAINT team_functions_pkey PRIMARY KEY (id);


--
-- Name: team_leads team_leads_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.team_leads
    ADD CONSTRAINT team_leads_pkey PRIMARY KEY (team_id, person_id);


--
-- Name: teams teams_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.teams
    ADD CONSTRAINT teams_pkey PRIMARY KEY (id);


--
-- Name: teams teams_season_id_slug_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.teams
    ADD CONSTRAINT teams_season_id_slug_key UNIQUE (season_id, slug);


--
-- Name: visitors visitors_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.visitors
    ADD CONSTRAINT visitors_pkey PRIMARY KEY (id);


--
-- Name: visitors visitors_team_id_group_label_week_of_key; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.visitors
    ADD CONSTRAINT visitors_team_id_group_label_week_of_key UNIQUE (team_id, group_label, week_of);


--
-- Name: workflow_cards workflow_cards_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.workflow_cards
    ADD CONSTRAINT workflow_cards_pkey PRIMARY KEY (id);


--
-- Name: cgl_disciplers_person; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX cgl_disciplers_person ON public.cgl_disciplers USING btree (person_id);


--
-- Name: checkins_person; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX checkins_person ON public.checkins USING btree (person_id);


--
-- Name: core_group_attendance_member; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX core_group_attendance_member ON public.core_group_attendance USING btree (member_id);


--
-- Name: disciple_meetings_ds; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX disciple_meetings_ds ON public.disciple_meetings USING btree (discipleship_id, met_on);


--
-- Name: disciple_meetings_logged_by; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX disciple_meetings_logged_by ON public.disciple_meetings USING btree (logged_by);


--
-- Name: disciple_notes_ds; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX disciple_notes_ds ON public.disciple_notes USING btree (discipleship_id, noted_on);


--
-- Name: disciple_notes_logged_by; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX disciple_notes_logged_by ON public.disciple_notes USING btree (logged_by);


--
-- Name: discipleships_disciple; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX discipleships_disciple ON public.discipleships USING btree (disciple_id);


--
-- Name: discipleships_leader; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX discipleships_leader ON public.discipleships USING btree (leader_id);


--
-- Name: leader_attendance_person; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX leader_attendance_person ON public.leader_attendance USING btree (pco_person_id);


--
-- Name: leader_events_held_on; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX leader_events_held_on ON public.leader_events USING btree (held_on);


--
-- Name: meetings_discipleship; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX meetings_discipleship ON public.meetings USING btree (discipleship_id);


--
-- Name: milestones_occurred_on; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX milestones_occurred_on ON public.milestones USING btree (occurred_on);


--
-- Name: milestones_reported_by; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX milestones_reported_by ON public.milestones USING btree (reported_by);


--
-- Name: milestones_reported_by_person; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX milestones_reported_by_person ON public.milestones USING btree (reported_by_person);


--
-- Name: reports_submitted_by; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX reports_submitted_by ON public.reports USING btree (submitted_by);


--
-- Name: seasons_one_current; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX seasons_one_current ON public.seasons USING btree (is_current) WHERE is_current;


--
-- Name: staff_disciplers_staff; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX staff_disciplers_staff ON public.staff_disciplers USING btree (staff_id);


--
-- Name: staff_goals_staff; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX staff_goals_staff ON public.staff_goals USING btree (staff_id, quarter);


--
-- Name: staff_meetings_discipler; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX staff_meetings_discipler ON public.staff_meetings USING btree (discipler_id);


--
-- Name: staff_meetings_pair; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX staff_meetings_pair ON public.staff_meetings USING btree (staff_id, discipler_id);


--
-- Name: team_leads_person; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX team_leads_person ON public.team_leads USING btree (person_id);


--
-- Name: workflow_cards_assignee; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX workflow_cards_assignee ON public.workflow_cards USING btree (assignee_pco_id);


--
-- Name: discipleships discipleships_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER discipleships_guard BEFORE UPDATE ON public.discipleships FOR EACH ROW EXECUTE FUNCTION public.discipleships_guard();


--
-- Name: ministry_settings ministry_settings_stamp; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER ministry_settings_stamp BEFORE INSERT OR UPDATE ON public.ministry_settings FOR EACH ROW EXECUTE FUNCTION public.ministry_settings_stamp();


--
-- Name: people people_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER people_guard BEFORE INSERT OR UPDATE ON public.people FOR EACH ROW EXECUTE FUNCTION public.people_guard();


--
-- Name: people people_keep_staff_email; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER people_keep_staff_email BEFORE UPDATE OF email ON public.people FOR EACH ROW EXECUTE FUNCTION public.people_keep_staff_email();


--
-- Name: people people_touch; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER people_touch BEFORE UPDATE ON public.people FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();


--
-- Name: reports reports_touch; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER reports_touch BEFORE UPDATE ON public.reports FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();


--
-- Name: staff staff_guard; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER staff_guard BEFORE UPDATE ON public.staff FOR EACH ROW EXECUTE FUNCTION public.staff_guard();


--
-- Name: staff_meetings staff_meetings_touch; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER staff_meetings_touch BEFORE UPDATE ON public.staff_meetings FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();


--
-- Name: staff_reports staff_reports_touch; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER staff_reports_touch BEFORE UPDATE ON public.staff_reports FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();


--
-- Name: staff staff_touch; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER staff_touch BEFORE UPDATE ON public.staff FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();


--
-- Name: cgl_disciplers cgl_disciplers_discipleship_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cgl_disciplers
    ADD CONSTRAINT cgl_disciplers_discipleship_id_fkey FOREIGN KEY (discipleship_id) REFERENCES public.discipleships(id) ON DELETE CASCADE;


--
-- Name: cgl_disciplers cgl_disciplers_person_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.cgl_disciplers
    ADD CONSTRAINT cgl_disciplers_person_id_fkey FOREIGN KEY (person_id) REFERENCES public.people(id) ON DELETE CASCADE;


--
-- Name: checkin_notes checkin_notes_checkin_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.checkin_notes
    ADD CONSTRAINT checkin_notes_checkin_id_fkey FOREIGN KEY (checkin_id) REFERENCES public.checkins(id) ON DELETE CASCADE;


--
-- Name: checkins checkins_discipleship_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.checkins
    ADD CONSTRAINT checkins_discipleship_id_fkey FOREIGN KEY (discipleship_id) REFERENCES public.discipleships(id) ON DELETE CASCADE;


--
-- Name: checkins checkins_person_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.checkins
    ADD CONSTRAINT checkins_person_id_fkey FOREIGN KEY (person_id) REFERENCES public.people(id) ON DELETE CASCADE;


--
-- Name: competency_completions competency_completions_discipleship_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.competency_completions
    ADD CONSTRAINT competency_completions_discipleship_id_fkey FOREIGN KEY (discipleship_id) REFERENCES public.discipleships(id) ON DELETE CASCADE;


--
-- Name: core_group_attendance core_group_attendance_event_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_group_attendance
    ADD CONSTRAINT core_group_attendance_event_id_fkey FOREIGN KEY (event_id) REFERENCES public.core_group_events(id) ON DELETE CASCADE;


--
-- Name: core_group_attendance core_group_attendance_member_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_group_attendance
    ADD CONSTRAINT core_group_attendance_member_id_fkey FOREIGN KEY (member_id) REFERENCES public.core_group_members(id) ON DELETE CASCADE;


--
-- Name: core_group_events core_group_events_core_group_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_group_events
    ADD CONSTRAINT core_group_events_core_group_id_fkey FOREIGN KEY (core_group_id) REFERENCES public.core_groups(id) ON DELETE CASCADE;


--
-- Name: core_group_members core_group_members_core_group_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_group_members
    ADD CONSTRAINT core_group_members_core_group_id_fkey FOREIGN KEY (core_group_id) REFERENCES public.core_groups(id) ON DELETE CASCADE;


--
-- Name: core_groups core_groups_team_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.core_groups
    ADD CONSTRAINT core_groups_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.teams(id) ON DELETE CASCADE;


--
-- Name: disciple_competencies disciple_competencies_discipleship_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.disciple_competencies
    ADD CONSTRAINT disciple_competencies_discipleship_id_fkey FOREIGN KEY (discipleship_id) REFERENCES public.discipleships(id) ON DELETE CASCADE;


--
-- Name: disciple_meetings disciple_meetings_discipleship_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.disciple_meetings
    ADD CONSTRAINT disciple_meetings_discipleship_id_fkey FOREIGN KEY (discipleship_id) REFERENCES public.discipleships(id) ON DELETE CASCADE;


--
-- Name: disciple_meetings disciple_meetings_logged_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.disciple_meetings
    ADD CONSTRAINT disciple_meetings_logged_by_fkey FOREIGN KEY (logged_by) REFERENCES auth.users(id) ON DELETE SET NULL;


--
-- Name: disciple_notes disciple_notes_discipleship_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.disciple_notes
    ADD CONSTRAINT disciple_notes_discipleship_id_fkey FOREIGN KEY (discipleship_id) REFERENCES public.discipleships(id) ON DELETE CASCADE;


--
-- Name: disciple_notes disciple_notes_logged_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.disciple_notes
    ADD CONSTRAINT disciple_notes_logged_by_fkey FOREIGN KEY (logged_by) REFERENCES auth.users(id) ON DELETE SET NULL;


--
-- Name: discipleships discipleships_disciple_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discipleships
    ADD CONSTRAINT discipleships_disciple_id_fkey FOREIGN KEY (disciple_id) REFERENCES public.people(id) ON DELETE CASCADE;


--
-- Name: discipleships discipleships_leader_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discipleships
    ADD CONSTRAINT discipleships_leader_id_fkey FOREIGN KEY (leader_id) REFERENCES public.people(id) ON DELETE CASCADE;


--
-- Name: discipleships discipleships_team_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.discipleships
    ADD CONSTRAINT discipleships_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.teams(id) ON DELETE CASCADE;


--
-- Name: issue_reports issue_reports_person_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.issue_reports
    ADD CONSTRAINT issue_reports_person_id_fkey FOREIGN KEY (person_id) REFERENCES public.people(id);


--
-- Name: leader_attendance leader_attendance_event_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.leader_attendance
    ADD CONSTRAINT leader_attendance_event_id_fkey FOREIGN KEY (event_id) REFERENCES public.leader_events(external_id) ON DELETE CASCADE;


--
-- Name: meetings meetings_discipleship_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.meetings
    ADD CONSTRAINT meetings_discipleship_id_fkey FOREIGN KEY (discipleship_id) REFERENCES public.discipleships(id) ON DELETE CASCADE;


--
-- Name: milestones milestones_reported_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.milestones
    ADD CONSTRAINT milestones_reported_by_fkey FOREIGN KEY (reported_by) REFERENCES auth.users(id) ON DELETE SET NULL;


--
-- Name: milestones milestones_reported_by_person_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.milestones
    ADD CONSTRAINT milestones_reported_by_person_fkey FOREIGN KEY (reported_by_person) REFERENCES public.people(id) ON DELETE SET NULL;


--
-- Name: ministry_settings ministry_settings_updated_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ministry_settings
    ADD CONSTRAINT ministry_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.people(id) ON DELETE SET NULL;


--
-- Name: people people_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.people
    ADD CONSTRAINT people_user_id_fkey FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE SET NULL;


--
-- Name: report_private report_private_report_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.report_private
    ADD CONSTRAINT report_private_report_id_fkey FOREIGN KEY (report_id) REFERENCES public.reports(id) ON DELETE CASCADE;


--
-- Name: reports reports_discipleship_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reports
    ADD CONSTRAINT reports_discipleship_id_fkey FOREIGN KEY (discipleship_id) REFERENCES public.discipleships(id) ON DELETE CASCADE;


--
-- Name: reports reports_submitted_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.reports
    ADD CONSTRAINT reports_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES auth.users(id) ON DELETE SET NULL;


--
-- Name: staff_disciplers staff_disciplers_discipler_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_disciplers
    ADD CONSTRAINT staff_disciplers_discipler_id_fkey FOREIGN KEY (discipler_id) REFERENCES public.people(id) ON DELETE CASCADE;


--
-- Name: staff_disciplers staff_disciplers_staff_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_disciplers
    ADD CONSTRAINT staff_disciplers_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.staff(person_id) ON DELETE CASCADE;


--
-- Name: staff_goals staff_goals_staff_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_goals
    ADD CONSTRAINT staff_goals_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.staff(person_id) ON DELETE CASCADE;


--
-- Name: staff_meetings staff_meetings_discipler_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_meetings
    ADD CONSTRAINT staff_meetings_discipler_id_fkey FOREIGN KEY (discipler_id) REFERENCES public.people(id) ON DELETE CASCADE;


--
-- Name: staff_meetings staff_meetings_staff_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_meetings
    ADD CONSTRAINT staff_meetings_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.staff(person_id) ON DELETE CASCADE;


--
-- Name: staff staff_person_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff
    ADD CONSTRAINT staff_person_id_fkey FOREIGN KEY (person_id) REFERENCES public.people(id) ON DELETE CASCADE;


--
-- Name: staff_reports staff_reports_staff_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.staff_reports
    ADD CONSTRAINT staff_reports_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.staff(person_id) ON DELETE CASCADE;


--
-- Name: team_leads team_leads_person_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.team_leads
    ADD CONSTRAINT team_leads_person_id_fkey FOREIGN KEY (person_id) REFERENCES public.people(id) ON DELETE CASCADE;


--
-- Name: team_leads team_leads_team_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.team_leads
    ADD CONSTRAINT team_leads_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.teams(id) ON DELETE CASCADE;


--
-- Name: teams teams_season_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.teams
    ADD CONSTRAINT teams_season_id_fkey FOREIGN KEY (season_id) REFERENCES public.seasons(id) ON DELETE CASCADE;


--
-- Name: visitors visitors_team_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.visitors
    ADD CONSTRAINT visitors_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.teams(id) ON DELETE CASCADE;


--
-- Name: academic_breaks; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.academic_breaks ENABLE ROW LEVEL SECURITY;

--
-- Name: academic_breaks academic_breaks_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY academic_breaks_admin ON public.academic_breaks TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: academic_breaks academic_breaks_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY academic_breaks_read ON public.academic_breaks FOR SELECT TO authenticated USING (true);


--
-- Name: core_group_attendance cg_attendance_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_attendance_admin ON public.core_group_attendance TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: core_group_attendance cg_attendance_cgl_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_attendance_cgl_read ON public.core_group_attendance FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.core_group_events e
  WHERE ((e.id = core_group_attendance.event_id) AND (e.core_group_id IN ( SELECT c.core_group_id
           FROM public.cgl_groups() c(core_group_id)))))));


--
-- Name: core_group_attendance cg_attendance_discipler_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_attendance_discipler_read ON public.core_group_attendance FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.core_group_events e
  WHERE ((e.id = core_group_attendance.event_id) AND (e.core_group_id IN ( SELECT x.core_group_id
           FROM public.discipler_groups() x(core_group_id)))))));


--
-- Name: core_group_attendance cg_attendance_lead; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_attendance_lead ON public.core_group_attendance TO authenticated USING ((EXISTS ( SELECT 1
   FROM (public.core_group_events e
     JOIN public.core_groups g ON ((g.id = e.core_group_id)))
  WHERE ((e.id = core_group_attendance.event_id) AND public.leads_team(g.team_id))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM (public.core_group_events e
     JOIN public.core_groups g ON ((g.id = e.core_group_id)))
  WHERE ((e.id = core_group_attendance.event_id) AND public.leads_team(g.team_id)))));


--
-- Name: core_group_attendance cg_attendance_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_attendance_read ON public.core_group_attendance FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM (public.core_group_events e
     JOIN public.core_groups g ON ((g.id = e.core_group_id)))
  WHERE ((e.id = core_group_attendance.event_id) AND public.can_view_team(g.team_id)))));


--
-- Name: core_group_events cg_events_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_events_admin ON public.core_group_events TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: core_group_events cg_events_cgl_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_events_cgl_read ON public.core_group_events FOR SELECT TO authenticated USING ((core_group_id IN ( SELECT c.core_group_id
   FROM public.cgl_groups() c(core_group_id))));


--
-- Name: core_group_events cg_events_discipler_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_events_discipler_read ON public.core_group_events FOR SELECT TO authenticated USING ((core_group_id IN ( SELECT x.core_group_id
   FROM public.discipler_groups() x(core_group_id))));


--
-- Name: core_group_events cg_events_lead; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_events_lead ON public.core_group_events TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.core_groups g
  WHERE ((g.id = core_group_events.core_group_id) AND public.leads_team(g.team_id))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.core_groups g
  WHERE ((g.id = core_group_events.core_group_id) AND public.leads_team(g.team_id)))));


--
-- Name: core_group_events cg_events_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_events_read ON public.core_group_events FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.core_groups g
  WHERE ((g.id = core_group_events.core_group_id) AND public.can_view_team(g.team_id)))));


--
-- Name: core_group_members cg_members_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_members_admin ON public.core_group_members TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: core_group_members cg_members_cgl_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_members_cgl_read ON public.core_group_members FOR SELECT TO authenticated USING ((core_group_id IN ( SELECT c.core_group_id
   FROM public.cgl_groups() c(core_group_id))));


--
-- Name: core_group_members cg_members_discipler_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_members_discipler_read ON public.core_group_members FOR SELECT TO authenticated USING ((core_group_id IN ( SELECT x.core_group_id
   FROM public.discipler_groups() x(core_group_id))));


--
-- Name: core_group_members cg_members_lead; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_members_lead ON public.core_group_members TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.core_groups g
  WHERE ((g.id = core_group_members.core_group_id) AND public.leads_team(g.team_id))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.core_groups g
  WHERE ((g.id = core_group_members.core_group_id) AND public.leads_team(g.team_id)))));


--
-- Name: core_group_members cg_members_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cg_members_read ON public.core_group_members FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.core_groups g
  WHERE ((g.id = core_group_members.core_group_id) AND public.can_view_team(g.team_id)))));


--
-- Name: cgl_disciplers; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.cgl_disciplers ENABLE ROW LEVEL SECURITY;

--
-- Name: cgl_disciplers cgl_disciplers_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cgl_disciplers_admin ON public.cgl_disciplers TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: cgl_disciplers cgl_disciplers_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY cgl_disciplers_read ON public.cgl_disciplers FOR SELECT TO authenticated USING ((public.is_admin() OR (EXISTS ( SELECT 1
   FROM public.people p
  WHERE ((p.id = cgl_disciplers.person_id) AND (p.user_id = auth.uid()))))));


--
-- Name: checkin_notes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.checkin_notes ENABLE ROW LEVEL SECURITY;

--
-- Name: checkin_notes checkin_notes_rw; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY checkin_notes_rw ON public.checkin_notes TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.checkins c
  WHERE ((c.id = checkin_notes.checkin_id) AND public.can_read_notes(c.discipleship_id))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.checkins c
  WHERE ((c.id = checkin_notes.checkin_id) AND public.can_read_notes(c.discipleship_id)))));


--
-- Name: checkins; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.checkins ENABLE ROW LEVEL SECURITY;

--
-- Name: checkins checkins_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY checkins_read ON public.checkins FOR SELECT TO authenticated USING (public.can_view_discipleship(discipleship_id));


--
-- Name: checkins checkins_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY checkins_write ON public.checkins TO authenticated USING (public.can_write_discipleship(discipleship_id)) WITH CHECK (public.can_write_discipleship(discipleship_id));


--
-- Name: competency_completions competencies_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY competencies_read ON public.competency_completions FOR SELECT TO authenticated USING (public.can_view_discipleship(discipleship_id));


--
-- Name: competency_completions competencies_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY competencies_write ON public.competency_completions TO authenticated USING (public.can_write_discipleship(discipleship_id)) WITH CHECK (public.can_write_discipleship(discipleship_id));


--
-- Name: competency_completions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.competency_completions ENABLE ROW LEVEL SECURITY;

--
-- Name: core_group_attendance; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.core_group_attendance ENABLE ROW LEVEL SECURITY;

--
-- Name: core_group_events; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.core_group_events ENABLE ROW LEVEL SECURITY;

--
-- Name: core_group_members; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.core_group_members ENABLE ROW LEVEL SECURITY;

--
-- Name: core_groups; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.core_groups ENABLE ROW LEVEL SECURITY;

--
-- Name: core_groups core_groups_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY core_groups_admin ON public.core_groups TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: core_groups core_groups_cgl_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY core_groups_cgl_read ON public.core_groups FOR SELECT TO authenticated USING ((id IN ( SELECT c.core_group_id
   FROM public.cgl_groups() c(core_group_id))));


--
-- Name: core_groups core_groups_discipler_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY core_groups_discipler_read ON public.core_groups FOR SELECT TO authenticated USING ((id IN ( SELECT x.core_group_id
   FROM public.discipler_groups() x(core_group_id))));


--
-- Name: core_groups core_groups_lead; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY core_groups_lead ON public.core_groups TO authenticated USING (public.leads_team(team_id)) WITH CHECK (public.leads_team(team_id));


--
-- Name: core_groups core_groups_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY core_groups_read ON public.core_groups FOR SELECT TO authenticated USING (public.can_view_team(team_id));


--
-- Name: disciple_competencies; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.disciple_competencies ENABLE ROW LEVEL SECURITY;

--
-- Name: disciple_competencies disciple_competencies_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY disciple_competencies_read ON public.disciple_competencies FOR SELECT TO authenticated USING (public.can_view_disciple(discipleship_id));


--
-- Name: disciple_competencies disciple_competencies_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY disciple_competencies_write ON public.disciple_competencies TO authenticated USING (public.can_write_disciple(discipleship_id)) WITH CHECK (public.can_write_disciple(discipleship_id));


--
-- Name: disciple_meetings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.disciple_meetings ENABLE ROW LEVEL SECURITY;

--
-- Name: disciple_meetings disciple_meetings_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY disciple_meetings_read ON public.disciple_meetings FOR SELECT TO authenticated USING (public.can_view_disciple(discipleship_id));


--
-- Name: disciple_meetings disciple_meetings_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY disciple_meetings_write ON public.disciple_meetings TO authenticated USING (public.can_write_disciple(discipleship_id)) WITH CHECK (public.can_write_disciple(discipleship_id));


--
-- Name: disciple_notes; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.disciple_notes ENABLE ROW LEVEL SECURITY;

--
-- Name: disciple_notes disciple_notes_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY disciple_notes_read ON public.disciple_notes FOR SELECT TO authenticated USING (public.can_view_disciple(discipleship_id));


--
-- Name: disciple_notes disciple_notes_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY disciple_notes_write ON public.disciple_notes TO authenticated USING (public.can_write_disciple(discipleship_id)) WITH CHECK (public.can_write_disciple(discipleship_id));


--
-- Name: discipleships; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.discipleships ENABLE ROW LEVEL SECURITY;

--
-- Name: discipleships discipleships_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_admin ON public.discipleships TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: discipleships discipleships_cgl_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_cgl_delete ON public.discipleships FOR DELETE TO authenticated USING (((kind = 'fighting_for'::text) AND (leader_id = public.current_person_id()) AND (team_id IN ( SELECT c.team_id
   FROM public.cgl_teams() c(team_id)))));


--
-- Name: discipleships discipleships_cgl_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_cgl_insert ON public.discipleships FOR INSERT TO authenticated WITH CHECK (((kind = ANY (ARRAY['core'::text, 'fighting_for'::text])) AND (leader_id = public.current_person_id()) AND (team_id IN ( SELECT c.team_id
   FROM public.cgl_teams() c(team_id)))));


--
-- Name: discipleships discipleships_cgl_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_cgl_read ON public.discipleships FOR SELECT TO authenticated USING (public.cgl_sees(id));


--
-- Name: discipleships discipleships_cgl_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_cgl_update ON public.discipleships FOR UPDATE TO authenticated USING (((kind = ANY (ARRAY['core'::text, 'fighting_for'::text])) AND (leader_id = public.current_person_id()) AND (team_id IN ( SELECT c.team_id
   FROM public.cgl_teams() c(team_id))))) WITH CHECK (((kind = ANY (ARRAY['core'::text, 'fighting_for'::text])) AND (leader_id = public.current_person_id()) AND (team_id IN ( SELECT c.team_id
   FROM public.cgl_teams() c(team_id)))));


--
-- Name: discipleships discipleships_discipler_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_discipler_delete ON public.discipleships FOR DELETE TO authenticated USING (((kind = ANY (ARRAY['core'::text, 'fighting_for'::text])) AND public.disciples_cgl_on(team_id, leader_id)));


--
-- Name: discipleships discipleships_discipler_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_discipler_insert ON public.discipleships FOR INSERT TO authenticated WITH CHECK (((kind = ANY (ARRAY['core'::text, 'fighting_for'::text])) AND public.disciples_cgl_on(team_id, leader_id)));


--
-- Name: discipleships discipleships_discipler_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_discipler_read ON public.discipleships FOR SELECT TO authenticated USING (public.discipler_sees(id));


--
-- Name: discipleships discipleships_discipler_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_discipler_update ON public.discipleships FOR UPDATE TO authenticated USING (((kind = ANY (ARRAY['core'::text, 'fighting_for'::text])) AND public.disciples_cgl_on(team_id, leader_id))) WITH CHECK (((kind = ANY (ARRAY['core'::text, 'fighting_for'::text])) AND public.disciples_cgl_on(team_id, leader_id)));


--
-- Name: discipleships discipleships_lead; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_lead ON public.discipleships TO authenticated USING (public.leads_team(team_id)) WITH CHECK (public.leads_team(team_id));


--
-- Name: discipleships discipleships_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY discipleships_read ON public.discipleships FOR SELECT TO authenticated USING (public.can_view_team(team_id));


--
-- Name: issue_reports; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.issue_reports ENABLE ROW LEVEL SECURITY;

--
-- Name: issue_reports issue_reports_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY issue_reports_insert ON public.issue_reports FOR INSERT TO authenticated WITH CHECK ((person_id = public.current_person_id()));


--
-- Name: issue_reports issue_reports_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY issue_reports_read ON public.issue_reports FOR SELECT TO authenticated USING ((public.is_admin() OR (person_id = public.current_person_id())));


--
-- Name: leader_attendance; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.leader_attendance ENABLE ROW LEVEL SECURITY;

--
-- Name: leader_attendance leader_attendance_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY leader_attendance_admin ON public.leader_attendance TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: leader_attendance leader_attendance_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY leader_attendance_read ON public.leader_attendance FOR SELECT TO authenticated USING ((public.is_admin() OR (EXISTS ( SELECT 1
   FROM public.people p
  WHERE ((p.pco_person_id = leader_attendance.pco_person_id) AND public.can_view_person(p.id))))));


--
-- Name: leader_events; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.leader_events ENABLE ROW LEVEL SECURITY;

--
-- Name: leader_events leader_events_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY leader_events_admin ON public.leader_events TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: leader_events leader_events_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY leader_events_read ON public.leader_events FOR SELECT TO authenticated USING (true);


--
-- Name: meetings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.meetings ENABLE ROW LEVEL SECURITY;

--
-- Name: meetings meetings_cgl_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY meetings_cgl_read ON public.meetings FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.discipleships d
  WHERE ((d.id = meetings.discipleship_id) AND (d.kind = 'resource'::text) AND (d.disciple_id = public.current_person_id())))));


--
-- Name: meetings meetings_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY meetings_read ON public.meetings FOR SELECT TO authenticated USING (public.can_view_discipleship(discipleship_id));


--
-- Name: meetings meetings_write; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY meetings_write ON public.meetings TO authenticated USING (public.can_write_discipleship(discipleship_id)) WITH CHECK (public.can_write_discipleship(discipleship_id));


--
-- Name: milestones; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.milestones ENABLE ROW LEVEL SECURITY;

--
-- Name: milestones milestones_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY milestones_delete ON public.milestones FOR DELETE TO authenticated USING (public.is_admin());


--
-- Name: milestones milestones_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY milestones_insert ON public.milestones FOR INSERT TO authenticated WITH CHECK ((public.is_admin() AND (reported_by = auth.uid())));


--
-- Name: milestones milestones_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY milestones_read ON public.milestones FOR SELECT TO authenticated USING ((public.is_admin() OR public.leads_any_team()));


--
-- Name: milestones milestones_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY milestones_update ON public.milestones FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: ministry_settings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.ministry_settings ENABLE ROW LEVEL SECURITY;

--
-- Name: ministry_settings ministry_settings_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ministry_settings_admin ON public.ministry_settings TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: ministry_settings ministry_settings_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY ministry_settings_read ON public.ministry_settings FOR SELECT TO anon, authenticated USING (true);


--
-- Name: pco_new_profiles; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.pco_new_profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: pco_new_profiles pco_new_profiles_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY pco_new_profiles_admin ON public.pco_new_profiles TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: people; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.people ENABLE ROW LEVEL SECURITY;

--
-- Name: people people_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY people_admin ON public.people TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: people people_cgl_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY people_cgl_insert ON public.people FOR INSERT TO authenticated WITH CHECK ((EXISTS ( SELECT 1
   FROM public.cgl_teams() cgl_teams(team_id))));


--
-- Name: people people_cgl_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY people_cgl_update ON public.people FOR UPDATE TO authenticated USING (public.cgl_lists_person(id)) WITH CHECK (public.cgl_lists_person(id));


--
-- Name: people people_discipler_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY people_discipler_insert ON public.people FOR INSERT TO authenticated WITH CHECK ((EXISTS ( SELECT 1
   FROM (public.cgl_disciplers h
     JOIN public.people p ON ((p.id = h.person_id)))
  WHERE (p.user_id = auth.uid()))));


--
-- Name: people people_discipler_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY people_discipler_update ON public.people FOR UPDATE TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.discipleships d
  WHERE ((d.disciple_id = people.id) AND (d.kind = ANY (ARRAY['core'::text, 'fighting_for'::text])) AND public.disciples_cgl_on(d.team_id, d.leader_id))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.discipleships d
  WHERE ((d.disciple_id = people.id) AND (d.kind = ANY (ARRAY['core'::text, 'fighting_for'::text])) AND public.disciples_cgl_on(d.team_id, d.leader_id)))));


--
-- Name: people people_lead_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY people_lead_insert ON public.people FOR INSERT TO authenticated WITH CHECK (public.leads_any_team());


--
-- Name: people people_lead_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY people_lead_update ON public.people FOR UPDATE TO authenticated USING ((public.leads_any_team() AND public.can_view_person(id))) WITH CHECK ((public.leads_any_team() AND public.can_view_person(id)));


--
-- Name: people people_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY people_read ON public.people FOR SELECT TO authenticated USING (public.can_view_person(id));


--
-- Name: report_private; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.report_private ENABLE ROW LEVEL SECURITY;

--
-- Name: report_private report_private_rw; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY report_private_rw ON public.report_private TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.reports r
  WHERE ((r.id = report_private.report_id) AND public.can_read_notes(r.discipleship_id))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.reports r
  WHERE ((r.id = report_private.report_id) AND public.can_read_notes(r.discipleship_id)))));


--
-- Name: reports; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.reports ENABLE ROW LEVEL SECURITY;

--
-- Name: reports reports_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY reports_delete ON public.reports FOR DELETE TO authenticated USING (public.is_admin());


--
-- Name: reports reports_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY reports_insert ON public.reports FOR INSERT TO authenticated WITH CHECK (public.can_write_discipleship(discipleship_id));


--
-- Name: reports reports_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY reports_read ON public.reports FOR SELECT TO authenticated USING (public.can_view_discipleship(discipleship_id));


--
-- Name: reports reports_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY reports_update ON public.reports FOR UPDATE TO authenticated USING (public.can_write_discipleship(discipleship_id)) WITH CHECK (public.can_write_discipleship(discipleship_id));


--
-- Name: seasons; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.seasons ENABLE ROW LEVEL SECURITY;

--
-- Name: seasons seasons_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY seasons_admin ON public.seasons TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: seasons seasons_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY seasons_read ON public.seasons FOR SELECT TO authenticated USING ((public.current_person_id() IS NOT NULL));


--
-- Name: staff; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.staff ENABLE ROW LEVEL SECURITY;

--
-- Name: staff staff_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_admin ON public.staff TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: staff_disciplers; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.staff_disciplers ENABLE ROW LEVEL SECURITY;

--
-- Name: staff_disciplers staff_disciplers_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_disciplers_admin ON public.staff_disciplers TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: staff_disciplers staff_disciplers_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_disciplers_read ON public.staff_disciplers FOR SELECT TO authenticated USING ((public.is_admin() OR (discipler_id = public.current_person_id()) OR (staff_id = public.current_person_id())));


--
-- Name: staff_goals; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.staff_goals ENABLE ROW LEVEL SECURITY;

--
-- Name: staff_goals staff_goals_rw; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_goals_rw ON public.staff_goals TO authenticated USING (public.can_view_staff(staff_id)) WITH CHECK (public.can_view_staff(staff_id));


--
-- Name: staff_meetings; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.staff_meetings ENABLE ROW LEVEL SECURITY;

--
-- Name: staff_meetings staff_meetings_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_meetings_delete ON public.staff_meetings FOR DELETE TO authenticated USING ((public.is_admin() OR (discipler_id = public.current_person_id())));


--
-- Name: staff_meetings staff_meetings_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_meetings_insert ON public.staff_meetings FOR INSERT TO authenticated WITH CHECK ((public.is_admin() OR ((discipler_id = public.current_person_id()) AND public.disciples_staff(staff_id))));


--
-- Name: staff_meetings staff_meetings_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_meetings_read ON public.staff_meetings FOR SELECT TO authenticated USING ((public.is_admin() OR (staff_id = public.current_person_id()) OR (discipler_id = public.current_person_id())));


--
-- Name: staff_meetings staff_meetings_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_meetings_update ON public.staff_meetings FOR UPDATE TO authenticated USING ((public.is_admin() OR (discipler_id = public.current_person_id()))) WITH CHECK ((public.is_admin() OR ((discipler_id = public.current_person_id()) AND public.disciples_staff(staff_id))));


--
-- Name: staff staff_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_read ON public.staff FOR SELECT TO authenticated USING (public.can_view_staff(person_id));


--
-- Name: staff_reports; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.staff_reports ENABLE ROW LEVEL SECURITY;

--
-- Name: staff_reports staff_reports_delete; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_reports_delete ON public.staff_reports FOR DELETE TO authenticated USING (public.is_admin());


--
-- Name: staff_reports staff_reports_insert; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_reports_insert ON public.staff_reports FOR INSERT TO authenticated WITH CHECK (public.can_view_staff(staff_id));


--
-- Name: staff_reports staff_reports_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_reports_read ON public.staff_reports FOR SELECT TO authenticated USING (public.can_view_staff(staff_id));


--
-- Name: staff_reports staff_reports_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_reports_update ON public.staff_reports FOR UPDATE TO authenticated USING (public.can_view_staff(staff_id)) WITH CHECK (public.can_view_staff(staff_id));


--
-- Name: staff staff_self_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY staff_self_update ON public.staff FOR UPDATE TO authenticated USING (public.can_view_staff(person_id)) WITH CHECK (public.can_view_staff(person_id));


--
-- Name: sync_runs; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.sync_runs ENABLE ROW LEVEL SECURITY;

--
-- Name: sync_runs sync_runs_admin_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY sync_runs_admin_read ON public.sync_runs FOR SELECT TO authenticated USING (public.is_admin());


--
-- Name: team_functions; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.team_functions ENABLE ROW LEVEL SECURITY;

--
-- Name: team_functions team_functions_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY team_functions_admin ON public.team_functions TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: team_functions team_functions_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY team_functions_read ON public.team_functions FOR SELECT TO authenticated USING ((public.is_admin() OR (EXISTS ( SELECT 1
   FROM (public.staff s
     JOIN public.people p ON ((p.id = s.person_id)))
  WHERE (s.active AND (p.user_id = auth.uid()))))));


--
-- Name: team_leads; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.team_leads ENABLE ROW LEVEL SECURITY;

--
-- Name: team_leads team_leads_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY team_leads_admin ON public.team_leads TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: team_leads team_leads_cgl_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY team_leads_cgl_read ON public.team_leads FOR SELECT TO authenticated USING ((team_id IN ( SELECT c.team_id
   FROM public.cgl_teams() c(team_id))));


--
-- Name: team_leads team_leads_lead; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY team_leads_lead ON public.team_leads TO authenticated USING (public.leads_team(team_id)) WITH CHECK (public.leads_team(team_id));


--
-- Name: team_leads team_leads_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY team_leads_read ON public.team_leads FOR SELECT TO authenticated USING (public.can_view_team(team_id));


--
-- Name: teams; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.teams ENABLE ROW LEVEL SECURITY;

--
-- Name: teams teams_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY teams_admin ON public.teams TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: teams teams_cgl_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY teams_cgl_read ON public.teams FOR SELECT TO authenticated USING ((id IN ( SELECT c.team_id
   FROM public.cgl_teams() c(team_id))));


--
-- Name: teams teams_discipler_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY teams_discipler_read ON public.teams FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM ((public.cgl_disciplers h
     JOIN public.people p ON ((p.id = h.person_id)))
     JOIN public.discipleships r ON ((r.id = h.discipleship_id)))
  WHERE ((r.team_id = teams.id) AND (p.user_id = auth.uid())))));


--
-- Name: teams teams_lead_update; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY teams_lead_update ON public.teams FOR UPDATE TO authenticated USING (public.leads_team(id)) WITH CHECK (public.leads_team(id));


--
-- Name: teams teams_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY teams_read ON public.teams FOR SELECT TO authenticated USING (public.can_view_team(id));


--
-- Name: visitors; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.visitors ENABLE ROW LEVEL SECURITY;

--
-- Name: visitors visitors_admin; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY visitors_admin ON public.visitors TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());


--
-- Name: visitors visitors_lead; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY visitors_lead ON public.visitors TO authenticated USING (public.leads_team(team_id)) WITH CHECK (public.leads_team(team_id));


--
-- Name: visitors visitors_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY visitors_read ON public.visitors FOR SELECT TO authenticated USING (public.can_view_team(team_id));


--
-- Name: workflow_cards; Type: ROW SECURITY; Schema: public; Owner: -
--

ALTER TABLE public.workflow_cards ENABLE ROW LEVEL SECURITY;

--
-- Name: workflow_cards workflow_cards_cgl_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY workflow_cards_cgl_read ON public.workflow_cards FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.people p
  WHERE ((p.user_id = auth.uid()) AND (p.pco_person_id = workflow_cards.assignee_pco_id)))));


--
-- Name: workflow_cards workflow_cards_read; Type: POLICY; Schema: public; Owner: -
--

CREATE POLICY workflow_cards_read ON public.workflow_cards FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM (public.people p
     JOIN public.discipleships d ON ((d.disciple_id = p.id)))
  WHERE ((p.pco_person_id = workflow_cards.assignee_pco_id) AND (d.kind = 'resource'::text) AND public.can_view_discipleship(d.id)))));


--
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: -
--

GRANT USAGE ON SCHEMA public TO authenticated;
GRANT USAGE ON SCHEMA public TO service_role;


--
-- Name: FUNCTION can_read_notes(ds uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.can_read_notes(ds uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.can_read_notes(ds uuid) TO authenticated;


--
-- Name: FUNCTION can_view_disciple(ds uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.can_view_disciple(ds uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.can_view_disciple(ds uuid) TO authenticated;


--
-- Name: FUNCTION can_view_discipleship(ds uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.can_view_discipleship(ds uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.can_view_discipleship(ds uuid) TO authenticated;


--
-- Name: FUNCTION can_view_person(pid uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.can_view_person(pid uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.can_view_person(pid uuid) TO authenticated;


--
-- Name: FUNCTION can_view_staff(sid uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.can_view_staff(sid uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.can_view_staff(sid uuid) TO authenticated;


--
-- Name: FUNCTION can_view_team(t uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.can_view_team(t uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.can_view_team(t uuid) TO authenticated;


--
-- Name: FUNCTION can_write_disciple(ds uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.can_write_disciple(ds uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.can_write_disciple(ds uuid) TO authenticated;


--
-- Name: FUNCTION can_write_discipleship(ds uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.can_write_discipleship(ds uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.can_write_discipleship(ds uuid) TO authenticated;


--
-- Name: FUNCTION cgl_groups(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.cgl_groups() FROM PUBLIC;
GRANT ALL ON FUNCTION public.cgl_groups() TO authenticated;


--
-- Name: FUNCTION cgl_lists_person(pid uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.cgl_lists_person(pid uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.cgl_lists_person(pid uuid) TO authenticated;


--
-- Name: FUNCTION cgl_peers(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.cgl_peers() FROM PUBLIC;
GRANT ALL ON FUNCTION public.cgl_peers() TO authenticated;


--
-- Name: FUNCTION cgl_sees(ds uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.cgl_sees(ds uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.cgl_sees(ds uuid) TO authenticated;


--
-- Name: FUNCTION cgl_teams(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.cgl_teams() FROM PUBLIC;
GRANT ALL ON FUNCTION public.cgl_teams() TO authenticated;


--
-- Name: FUNCTION check_sync_token(t text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.check_sync_token(t text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.check_sync_token(t text) TO service_role;


--
-- Name: FUNCTION current_person_id(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.current_person_id() FROM PUBLIC;
GRANT ALL ON FUNCTION public.current_person_id() TO authenticated;


--
-- Name: FUNCTION discipler_groups(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.discipler_groups() FROM PUBLIC;
GRANT ALL ON FUNCTION public.discipler_groups() TO authenticated;


--
-- Name: FUNCTION discipler_sees(ds uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.discipler_sees(ds uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.discipler_sees(ds uuid) TO authenticated;


--
-- Name: FUNCTION disciples_cgl(ds uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.disciples_cgl(ds uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.disciples_cgl(ds uuid) TO authenticated;


--
-- Name: FUNCTION disciples_cgl_on(team uuid, leader uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.disciples_cgl_on(team uuid, leader uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.disciples_cgl_on(team uuid, leader uuid) TO authenticated;


--
-- Name: FUNCTION disciples_profile_cgl(ds uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.disciples_profile_cgl(ds uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.disciples_profile_cgl(ds uuid) TO authenticated;


--
-- Name: FUNCTION disciples_staff(sid uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.disciples_staff(sid uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.disciples_staff(sid uuid) TO authenticated;


--
-- Name: FUNCTION discipleships_guard(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.discipleships_guard() FROM PUBLIC;


--
-- Name: FUNCTION find_discipleship_profiles(q text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.find_discipleship_profiles(q text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.find_discipleship_profiles(q text) TO authenticated;


--
-- Name: FUNCTION is_admin(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC;
GRANT ALL ON FUNCTION public.is_admin() TO authenticated;


--
-- Name: FUNCTION leads_any_team(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.leads_any_team() FROM PUBLIC;
GRANT ALL ON FUNCTION public.leads_any_team() TO authenticated;


--
-- Name: FUNCTION leads_team(t uuid); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.leads_team(t uuid) FROM PUBLIC;
GRANT ALL ON FUNCTION public.leads_team(t uuid) TO authenticated;


--
-- Name: FUNCTION link_auth_user(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.link_auth_user() FROM PUBLIC;


--
-- Name: FUNCTION link_me(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.link_me() FROM PUBLIC;
GRANT ALL ON FUNCTION public.link_me() TO authenticated;


--
-- Name: FUNCTION link_person_to_pco(pid uuid, pco_id text); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.link_person_to_pco(pid uuid, pco_id text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.link_person_to_pco(pid uuid, pco_id text) TO authenticated;


--
-- Name: FUNCTION people_guard(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.people_guard() FROM PUBLIC;


--
-- Name: FUNCTION report_meetings(ids uuid[]); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.report_meetings(ids uuid[]) FROM PUBLIC;
GRANT ALL ON FUNCTION public.report_meetings(ids uuid[]) TO authenticated;


--
-- Name: FUNCTION run_pco_sync(dry_run boolean); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.run_pco_sync(dry_run boolean) FROM PUBLIC;


--
-- Name: FUNCTION staff_guard(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.staff_guard() FROM PUBLIC;


--
-- Name: FUNCTION staff_reports_start(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.staff_reports_start() FROM PUBLIC;
GRANT ALL ON FUNCTION public.staff_reports_start() TO authenticated;


--
-- Name: FUNCTION staff_students(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.staff_students() FROM PUBLIC;
GRANT ALL ON FUNCTION public.staff_students() TO authenticated;


--
-- Name: FUNCTION staff_team_map(); Type: ACL; Schema: public; Owner: -
--

REVOKE ALL ON FUNCTION public.staff_team_map() FROM PUBLIC;
GRANT ALL ON FUNCTION public.staff_team_map() TO authenticated;


--
-- Name: TABLE academic_breaks; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.academic_breaks TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.academic_breaks TO service_role;


--
-- Name: TABLE cgl_disciplers; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.cgl_disciplers TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.cgl_disciplers TO service_role;


--
-- Name: TABLE checkin_notes; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.checkin_notes TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.checkin_notes TO service_role;


--
-- Name: TABLE checkins; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.checkins TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.checkins TO service_role;


--
-- Name: TABLE competency_completions; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.competency_completions TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.competency_completions TO service_role;


--
-- Name: TABLE core_group_attendance; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.core_group_attendance TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.core_group_attendance TO service_role;


--
-- Name: TABLE core_group_events; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.core_group_events TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.core_group_events TO service_role;


--
-- Name: TABLE core_group_members; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.core_group_members TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.core_group_members TO service_role;


--
-- Name: TABLE core_groups; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.core_groups TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.core_groups TO service_role;


--
-- Name: TABLE disciple_competencies; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.disciple_competencies TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.disciple_competencies TO service_role;


--
-- Name: TABLE disciple_meetings; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.disciple_meetings TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.disciple_meetings TO service_role;


--
-- Name: TABLE disciple_notes; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.disciple_notes TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.disciple_notes TO service_role;


--
-- Name: TABLE discipleships; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.discipleships TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.discipleships TO service_role;


--
-- Name: TABLE issue_reports; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.issue_reports TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.issue_reports TO service_role;


--
-- Name: SEQUENCE issue_reports_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,USAGE ON SEQUENCE public.issue_reports_id_seq TO service_role;


--
-- Name: TABLE leader_attendance; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.leader_attendance TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.leader_attendance TO service_role;


--
-- Name: TABLE leader_events; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.leader_events TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.leader_events TO service_role;


--
-- Name: TABLE meetings; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.meetings TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.meetings TO service_role;


--
-- Name: TABLE milestones; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.milestones TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.milestones TO service_role;


--
-- Name: TABLE ministry_settings; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.ministry_settings TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.ministry_settings TO service_role;
GRANT SELECT ON TABLE public.ministry_settings TO anon;


--
-- Name: TABLE pco_new_profiles; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.pco_new_profiles TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.pco_new_profiles TO service_role;


--
-- Name: TABLE people; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.people TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.people TO service_role;


--
-- Name: TABLE report_private; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.report_private TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.report_private TO service_role;


--
-- Name: TABLE reports; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.reports TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.reports TO service_role;


--
-- Name: TABLE seasons; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.seasons TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.seasons TO service_role;


--
-- Name: TABLE staff; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff TO service_role;


--
-- Name: TABLE staff_disciplers; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff_disciplers TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff_disciplers TO service_role;


--
-- Name: TABLE staff_goals; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff_goals TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff_goals TO service_role;


--
-- Name: TABLE staff_meetings; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff_meetings TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff_meetings TO service_role;


--
-- Name: TABLE staff_reports; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff_reports TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.staff_reports TO service_role;


--
-- Name: TABLE sync_runs; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT ON TABLE public.sync_runs TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.sync_runs TO service_role;


--
-- Name: SEQUENCE sync_runs_id_seq; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,USAGE ON SEQUENCE public.sync_runs_id_seq TO service_role;


--
-- Name: TABLE team_functions; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.team_functions TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.team_functions TO service_role;


--
-- Name: TABLE team_leads; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.team_leads TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.team_leads TO service_role;


--
-- Name: TABLE teams; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.teams TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.teams TO service_role;


--
-- Name: TABLE visitors; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.visitors TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.visitors TO service_role;


--
-- Name: TABLE workflow_cards; Type: ACL; Schema: public; Owner: -
--

GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.workflow_cards TO authenticated;
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE public.workflow_cards TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR SEQUENCES; Type: DEFAULT ACL; Schema: public; Owner: -
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT SELECT,USAGE ON SEQUENCES TO service_role;


--
-- Name: DEFAULT PRIVILEGES FOR TABLES; Type: DEFAULT ACL; Schema: public; Owner: -
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT SELECT,INSERT,DELETE,UPDATE ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public GRANT SELECT,INSERT,DELETE,UPDATE ON TABLES TO service_role;


--
-- PostgreSQL database dump complete
--




-- ---------- signing up links the account to the people row with the same email ----------
CREATE TRIGGER on_auth_user_created AFTER INSERT ON auth.users FOR EACH ROW EXECUTE FUNCTION public.link_auth_user();

-- ---------- tables made later get the same grants ----------
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO service_role;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO authenticated;
ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT USAGE, SELECT ON SEQUENCES TO service_role;

-- ---------- the settings row ----------
INSERT INTO public.ministry_settings (id, settings) VALUES (1, '{}') ON CONFLICT (id) DO NOTHING;
