// Trellis storage on Supabase.
//
// The UI works on one nested object per team:
//   teams[slug] = { id: slug, name, colorKey, pairings, visitors, coreGroups,
//                   leaders: { personId: { id, name, disciples: [disciple] } } }
//   disciple    = { id: discipleship id, personId, name, discipling, fightingFor,
//                   meetings, competencies, checkins, reports }
//   discipling / fightingFor items = { id: person id, name, addedAt, ds: that list row's discipleship id,
//                                      pco: their Planning Center person id, when linked }
// load() also returns profiles[ds] = { meetings, competencies, notes, reported } for each discipling
// row: the Core Group Leader's own log with that disciple (the CGL Discipleship module), plus the weeks
// Resource Leader Reports say they met (reported). Someone taken off a discipling list keeps their
// row (removed_on) and profile; load() returns them in past[], and putting them back restores both.
// load() builds that from rows (row-level security decides which rows come back), and the
// save functions diff against what was last loaded or saved and write only the changes.
// Writes run one at a time, in the order the UI made them.
(function () {
  "use strict";

  var sb = null;
  var seasonId = null;
  var teamUuid = {};   // slug -> teams.id
  var known = {};      // person id -> true, for people already in the database
  var synced = {};     // key -> JSON of what the database holds
  var queue = Promise.resolve();

  var PAGE = 1000;     // PostgREST's default row cap per request

  function clone(x) { return JSON.parse(JSON.stringify(x)); }
  function same(a, b) { return JSON.stringify(a) === JSON.stringify(b); }
  function nn(v) { return v === "" || v === undefined ? null : v; }

  async function run(builder) {
    var r = await builder;
    if (r.error) throw r.error;
    return r.data;
  }

  // Every row of a query, a page at a time.
  async function all(make) {
    var out = [];
    for (var from = 0; ; from += PAGE) {
      var rows = await run(make().range(from, from + PAGE - 1));
      out = out.concat(rows);
      if (rows.length < PAGE) return out;
    }
  }

  // Rows whose column is in ids, chunked so the URL stays short.
  async function allIn(table, cols, column, ids) {
    var out = [];
    for (var i = 0; i < ids.length; i += 100) {
      var chunk = ids.slice(i, i + 100);
      out = out.concat(await all(function () { return sb.from(table).select(cols).in(column, chunk); }));
    }
    return out;
  }

  function enqueue(fn) {
    var p = queue.then(fn);
    queue = p.catch(function () {});
    return p;
  }

  // ---------- auth ----------

  function init(url, key) {
    sb = window.supabase.createClient(url, key, { auth: { persistSession: true, detectSessionInUrl: true } });
    return sb;
  }

  async function session() {
    var r = await sb.auth.getSession();
    return r.data && r.data.session;
  }

  // Sign-in is by emailed code, not link: Microsoft 365's link scanner opens sign-in links
  // before the person does, which uses them up. The email template must show {{ .Token }} only.
  function sendCode(email) {
    return sb.auth.signInWithOtp({
      email: email.trim().toLowerCase(),
      options: { emailRedirectTo: window.location.origin + window.location.pathname }
    }).then(function (r) { if (r.error) throw r.error; });
  }

  function verifyCode(email, code) {
    return sb.auth.verifyOtp({ email: email.trim().toLowerCase(), token: code.replace(/\D/g, ""), type: "email" })
      .then(function (r) { if (r.error) throw r.error; });
  }

  function signOut() { return sb.auth.signOut(); }

  function onSignIn(cb) {
    sb.auth.onAuthStateChange(function (event) { if (event === "SIGNED_IN") cb(); });
  }

  // Who is signed in, and what they may do. Null when the account is not on the roster yet.
  async function whoAmI() {
    var pid = await run(sb.rpc("link_me"));
    if (!pid) return null;
    var p = (await run(sb.from("people").select("id, full_name, is_admin").eq("id", pid)))[0];
    var leads = await run(sb.from("team_leads").select("team_id").eq("person_id", pid));
    var helps = await run(sb.from("cgl_disciplers").select("discipleship_id").eq("person_id", pid));
    var staff = await run(sb.from("staff").select("person_id").eq("person_id", pid).eq("active", true));
    var staffHelps = await run(sb.from("staff_disciplers").select("staff_id").eq("discipler_id", pid));
    var cglTeams = await run(sb.rpc("cgl_teams"));
    return {
      id: pid,
      name: p.full_name,
      isAdmin: !!p.is_admin,
      leadTeams: leads.map(function (r) { return r.team_id; }),
      // CGLs this person disciples without leading their team: their records only
      disciplerOf: helps.map(function (r) { return r.discipleship_id; }),
      // On staff: files the Weekly Staff Report and has a profile
      isStaff: staff.length > 0,
      // Staff this person disciples: their meeting logs
      staffDisciples: staffHelps.map(function (r) { return r.staff_id; }),
      // Teams this school year on which this person is a Core Group Leader: their discipleship module
      cglTeams: (cglTeams || []).map(function (r) { return r.team_id; })
    };
  }

  // ---------- load ----------

  // opts.cgl: the signed-in person is a Core Group Leader, so also load the Core Groups they lead that are
  // filed under another team (otherGroups) and their co-leaders' Core Member profiles there (peers).
  async function load(opts) {
    opts = opts || {};
    var season = (await run(sb.from("seasons").select("id, name, starts_on, ends_on, new_profiles_since").eq("is_current", true)))[0];
    if (!season) return { season: null, teams: {} };
    seasonId = season.id;
    teamUuid = {}; known = {}; synced = {};

    var teamRows = await run(sb.from("teams").select("*").eq("season_id", seasonId).order("position"));
    var tids = teamRows.map(function (t) { return t.id; });
    var slugOf = {};
    teamRows.forEach(function (t) { slugOf[t.id] = t.slug; teamUuid[t.slug] = t.id; });

    var leadRows = await allIn("team_leads", "*", "team_id", tids);
    var dsRows = await allIn("discipleships", "*", "team_id", tids);
    var pids = {};
    leadRows.forEach(function (r) { pids[r.person_id] = 1; });
    dsRows.forEach(function (r) { pids[r.leader_id] = 1; pids[r.disciple_id] = 1; });
    var people = {}, pcoOf = {};
    (await allIn("people", "id, full_name, pco_person_id", "id", Object.keys(pids))).forEach(function (p) {
      people[p.id] = p.full_name; known[p.id] = true;
      if (p.pco_person_id) pcoOf[p.id] = p.pco_person_id;
    });

    var resource = dsRows.filter(function (r) { return r.kind === "resource"; });
    var rids = resource.map(function (r) { return r.id; });
    var [meetRows, compRows, repRows, ciRows, cgRows, visRows] = await Promise.all([
      allIn("meetings", "*", "discipleship_id", rids),
      allIn("competency_completions", "*", "discipleship_id", rids),
      allIn("reports", "*", "discipleship_id", rids),
      allIn("checkins", "*", "discipleship_id", rids),
      allIn("core_groups", "*", "team_id", tids),
      allIn("visitors", "*", "team_id", tids)
    ]);
    // Private rows come back only for admins and the CGL who wrote them.
    var [privRows, noteRows] = await Promise.all([
      allIn("report_private", "*", "report_id", repRows.map(function (r) { return r.id; })),
      allIn("checkin_notes", "*", "checkin_id", ciRows.map(function (r) { return r.id; }))
    ]);
    if (opts.cgl) {
      var haveG = {};
      cgRows.forEach(function (g) { haveG[g.id] = 1; });
      cgRows = cgRows.concat((await all(function () { return sb.from("core_groups").select("*"); }))
        .filter(function (g) { return !haveG[g.id] && !slugOf[g.team_id]; }));
    }
    var gids = cgRows.map(function (g) { return g.id; });
    var [memRows, evRows] = await Promise.all([
      allIn("core_group_members", "*", "core_group_id", gids),
      allIn("core_group_events", "*", "core_group_id", gids)
    ]);
    var attRows = await allIn("core_group_attendance", "*", "event_id", evRows.map(function (e) { return e.id; }));

    var teams = {};
    teamRows.forEach(function (t) {
      teams[t.slug] = {
        id: t.slug, name: t.name, colorKey: t.color_key, pairings: t.pairings || [], isDirect: !!t.is_direct,
        visitors: [], coreGroups: [], leaders: {}
      };
    });

    function leaderOf(slug, pid) {
      var t = teams[slug];
      if (!t.leaders[pid]) t.leaders[pid] = { id: pid, personId: pid, name: people[pid] || "Leader", disciples: [] };
      return t.leaders[pid];
    }
    leadRows.sort(function (a, b) { return a.position - b.position; })
      .forEach(function (r) { leaderOf(slugOf[r.team_id], r.person_id); });

    var byDs = {};
    var byTeamCgl = {}; // team uuid | CGL person id -> [disciple]
    dsRows.sort(function (a, b) { return a.position - b.position; });
    resource.forEach(function (r) {
      var d = {
        id: r.id, personId: r.disciple_id, name: people[r.disciple_id] || "", pco: pcoOf[r.disciple_id] || null,
        discipling: [], fightingFor: [], meetings: [], competencies: {}, checkins: [], reports: []
      };
      leaderOf(slugOf[r.team_id], r.leader_id).disciples.push(d);
      byDs[r.id] = d;
      (byTeamCgl[r.team_id + "|" + r.disciple_id] = byTeamCgl[r.team_id + "|" + r.disciple_id] || []).push(d);
    });
    var past = [];
    dsRows.forEach(function (r) {
      var field = r.kind === "core" ? "discipling" : r.kind === "fighting_for" ? "fightingFor" : null;
      if (!field) return;
      if (r.removed_on) {
        past.push({ ds: r.id, id: r.disciple_id, name: people[r.disciple_id] || "", addedAt: r.added_on || null,
          removedOn: r.removed_on, team: slugOf[r.team_id], cgl: r.leader_id, pco: pcoOf[r.disciple_id] || null });
        return;
      }
      (byTeamCgl[r.team_id + "|" + r.leader_id] || []).forEach(function (d) {
        var item = { id: r.disciple_id, name: people[r.disciple_id] || "", ds: r.id };
        if (r.added_on) item.addedAt = r.added_on;
        if (pcoOf[r.disciple_id]) item.pco = pcoOf[r.disciple_id];
        d[field].push(item);
      });
    });
    meetRows.sort(function (a, b) { return a.met_on < b.met_on ? -1 : a.met_on > b.met_on ? 1 : 0; })
      .forEach(function (m) {
        var x = { id: m.id, date: m.met_on, topic: m.topic };
        if (m.report_week) x.rw = m.report_week;
        byDs[m.discipleship_id].meetings.push(x);
      });
    compRows.forEach(function (c) { byDs[c.discipleship_id].competencies[c.competency] = c.completed_on; });

    var priv = {};
    privRows.forEach(function (p) { priv[p.report_id] = p; });
    repRows.forEach(function (r) {
      var x = { w: r.week_of };
      if (r.met !== null) x.met = r.met;
      if (r.topic_type) { x.ct = r.topic_type; x.cx = r.topic || ""; }
      if (r.jesus_count !== null) x.jesus = Number(r.jesus_count);
      if (r.church !== null && r.church !== undefined) x.ch = r.church;
      if (r.rating !== null) x.rate = r.rating;
      if (r.rating_missed) x.rna = true;
      if (r.workflow_moves && r.workflow_moves.length) x.wfm = r.workflow_moves;
      if (r.fighting_for_count !== null) x.fg = r.fighting_for_count;
      if (r.meetings_count !== null) x.hm = r.meetings_count;
      if (r.legacy) x.h = 1;
      if (r.submitted_at) x.at = r.submitted_at;
      var p = priv[r.id];
      if (p) {
        if (p.note) x.note = p.note;
        if (p.rating_why) x.why = p.rating_why;
        if (p.legacy_talk) x.tk = p.legacy_talk;
      }
      byDs[r.discipleship_id].reports.push(x);
    });
    var notes = {};
    noteRows.forEach(function (n) { notes[n.checkin_id] = n.note; });
    ciRows.forEach(function (c) {
      byDs[c.discipleship_id].checkins.push({ p: c.person_id, w: c.week_of, t: c.topic_type || "", x: c.topic || "", n: notes[c.id] || "" });
    });

    var members = {}, events = {};
    memRows.forEach(function (m) { members[m.id] = m; });
    evRows.forEach(function (e) { events[e.id] = { id: e.external_id, date: e.held_on, present: [], absent: [], visitors: e.visitor_count, _g: e.core_group_id }; });
    attRows.forEach(function (a) {
      var e = events[a.event_id], m = members[a.member_id];
      if (e && m) (a.present ? e.present : e.absent).push(m.external_id);
    });
    var otherGroups = [];
    cgRows.forEach(function (g) {
      (slugOf[g.team_id] ? teams[slugOf[g.team_id]].coreGroups : otherGroups).push({
        id: g.external_id, name: g.name, when: g.meets_when || "", cgl: g.leader_keys || [], tags: g.tags || [],
        people: memRows.filter(function (m) { return m.core_group_id === g.id; })
          .map(function (m) { return { id: m.external_id, name: m.name, role: m.role }; }),
        events: Object.keys(events).map(function (k) { return events[k]; })
          .filter(function (e) { return e._g === g.id; })
          .sort(function (a, b) { return a.date < b.date ? -1 : 1; })
          .map(function (e) { return { id: e.id, date: e.date, present: e.present, absent: e.absent, visitors: e.visitors }; })
      });
    });
    visRows.forEach(function (v) {
      teams[slugOf[v.team_id]].visitors.push({ g: v.group_label, w: v.week_of, v: v.visitor_count, m: v.met ? 1 : 0 });
    });

    Object.keys(teams).forEach(function (slug) {
      var t = teams[slug];
      markTeam(t);
      Object.keys(t.leaders).forEach(function (lid) {
        var l = t.leaders[lid];
        synced["L:" + slug + ":" + lid] = l.disciples.map(function (d) { return d.id; });
        l.disciples.forEach(function (d) { synced["D:" + d.id] = clone(d); });
      });
    });
    // A CGL's co-leaders on other teams: their Core Member profiles (row-level security decides which).
    var peers = [];
    if (opts.cgl) {
      var haveD = {};
      dsRows.forEach(function (r) { haveD[r.id] = 1; });
      var peerRows = (await all(function () { return sb.from("discipleships").select("*").eq("kind", "core").is("removed_on", null); }))
        .filter(function (r) { return !haveD[r.id]; });
      var need = {};
      peerRows.forEach(function (r) { if (!(r.leader_id in people)) need[r.leader_id] = 1; if (!(r.disciple_id in people)) need[r.disciple_id] = 1; });
      (await allIn("people", "id, full_name, pco_person_id", "id", Object.keys(need))).forEach(function (p) {
        people[p.id] = p.full_name; if (p.pco_person_id) pcoOf[p.id] = p.pco_person_id;
      });
      peers = peerRows.map(function (r) {
        return { ds: r.id, id: r.disciple_id, name: people[r.disciple_id] || "", addedAt: r.added_on || null, pco: pcoOf[r.disciple_id] || null,
          cgl: r.leader_id, cglName: people[r.leader_id] || "", cglPco: pcoOf[r.leader_id] || null };
      });
    }
    var profiles = await loadProfiles(dsRows.filter(function (r) { return r.kind === "core"; }).map(function (r) { return r.id; })
      .concat(peers.map(function (x) { return x.ds; })));
    return { season: season, teams: teams, profiles: profiles, past: past, otherGroups: otherGroups, peers: peers };
  }

  function markTeam(t) {
    synced["T:" + t.id] = clone({ name: t.name, colorKey: t.colorKey, pairings: t.pairings });
    synced["V:" + t.id] = clone(t.visitors || []);
    synced["G:" + t.id] = clone(t.coreGroups || []);
  }

  // ---------- save: people ----------

  // A plain insert, not an upsert: ON CONFLICT makes Postgres check the new row against the
  // read policy, and an RTL cannot read someone until they are on the team.
  async function ensurePerson(id, name) {
    if (known[id]) return id;
    var r = await sb.from("people").insert({ id: id, full_name: name });
    if (r.error && r.error.code !== "23505") throw r.error; // 23505: already exists
    known[id] = true;
    return id;
  }

  // ---------- save: teams ----------

  function saveTeam(t) {
    return enqueue(async function () {
      var meta = { name: t.name, colorKey: t.colorKey, pairings: t.pairings || [] };
      var tu = teamUuid[t.id];
      if (!tu) {
        var row = await run(sb.from("teams").insert({
          season_id: seasonId, slug: t.id, name: t.name, color_key: t.colorKey || "green",
          is_direct: !!t.isDirect, pairings: meta.pairings,
          position: Object.keys(teamUuid).length
        }).select("id"));
        tu = teamUuid[t.id] = row[0].id;
      } else if (!same(synced["T:" + t.id], meta)) {
        await run(sb.from("teams").update({ name: meta.name, color_key: meta.colorKey, pairings: meta.pairings }).eq("id", tu));
      }
      await saveVisitors(t, tu);
      await saveCoreGroups(t, tu);
      markTeam(t);
    });
  }

  async function saveVisitors(t, tu) {
    var prev = synced["V:" + t.id] || [], cur = t.visitors || [];
    if (same(prev, cur)) return;
    var key = function (v) { return v.g + "|" + v.w; };
    var curKeys = {};
    cur.forEach(function (v) { curKeys[key(v)] = 1; });
    var gone = prev.filter(function (v) { return !curKeys[key(v)]; });
    for (var i = 0; i < gone.length; i++) {
      await run(sb.from("visitors").delete().eq("team_id", tu).eq("group_label", gone[i].g).eq("week_of", gone[i].w));
    }
    if (cur.length) {
      await run(sb.from("visitors").upsert(cur.map(function (v) {
        return { team_id: tu, group_label: v.g, week_of: v.w, met: !!v.m, visitor_count: v.v || 0 };
      }), { onConflict: "team_id,group_label,week_of" }));
    }
  }

  // Core groups come from Planning Center imports; each import replaces a group's members and attendance.
  async function saveCoreGroups(t, tu) {
    var prev = synced["G:" + t.id] || [], cur = t.coreGroups || [];
    if (same(prev, cur)) return;
    var curIds = cur.map(function (g) { return String(g.id); });
    var gone = prev.map(function (g) { return String(g.id); }).filter(function (id) { return curIds.indexOf(id) < 0; });
    if (gone.length) await run(sb.from("core_groups").delete().eq("team_id", tu).in("external_id", gone));
    for (var i = 0; i < cur.length; i++) {
      var g = cur[i];
      var old = prev.filter(function (x) { return String(x.id) === String(g.id); })[0];
      if (old && same(old, g)) continue;
      var gid = (await run(sb.from("core_groups").upsert({
        team_id: tu, external_id: String(g.id), name: g.name, meets_when: g.when || null, leader_keys: g.cgl || []
      }, { onConflict: "team_id,external_id" }).select("id")))[0].id;
      // Replace members and events wholesale; attendance cascades with them.
      await run(sb.from("core_group_members").delete().eq("core_group_id", gid));
      await run(sb.from("core_group_events").delete().eq("core_group_id", gid));
      var mem = {};
      if ((g.people || []).length) {
        (await run(sb.from("core_group_members").insert(g.people.map(function (p) {
          return { core_group_id: gid, external_id: String(p.id), name: p.name, role: p.role === "leader" ? "leader" : "member" };
        })).select("id, external_id"))).forEach(function (m) { mem[m.external_id] = m.id; });
      }
      if ((g.events || []).length) {
        var evs = await run(sb.from("core_group_events").insert(g.events.map(function (e) {
          return { core_group_id: gid, external_id: String(e.id), held_on: e.date, visitor_count: e.visitors || 0 };
        })).select("id, external_id"));
        var evId = {};
        evs.forEach(function (e) { evId[e.external_id] = e.id; });
        var att = [];
        g.events.forEach(function (e) {
          (e.present || []).forEach(function (p) { if (mem[String(p)]) att.push({ event_id: evId[String(e.id)], member_id: mem[String(p)], present: true }); });
          (e.absent || []).forEach(function (p) { if (mem[String(p)]) att.push({ event_id: evId[String(e.id)], member_id: mem[String(p)], present: false }); });
        });
        for (var j = 0; j < att.length; j += 500) await run(sb.from("core_group_attendance").insert(att.slice(j, j + 500)));
      }
    }
  }

  function removeTeam(slug) {
    return enqueue(async function () {
      var tu = teamUuid[slug];
      if (!tu) return;
      await run(sb.from("teams").delete().eq("id", tu));
      delete teamUuid[slug];
    });
  }

  // ---------- save: leaders and their CGLs ----------

  function createLeader(t, lid) {
    return enqueue(async function () {
      var l = t.leaders[lid];
      l.personId = l.personId || lid;
      await ensurePerson(l.personId, l.name);
      await run(sb.from("team_leads").upsert({
        team_id: teamUuid[t.id], person_id: l.personId, position: Object.keys(t.leaders).indexOf(lid)
      }, { onConflict: "team_id,person_id", ignoreDuplicates: true }));
      await writeLeader(t, lid);
    });
  }

  function removeLeader(slug, lid) {
    return enqueue(async function () {
      var tu = teamUuid[slug];
      await run(sb.from("discipleships").delete().eq("team_id", tu).eq("kind", "resource").eq("leader_id", lid));
      await run(sb.from("team_leads").delete().eq("team_id", tu).eq("person_id", lid));
      delete synced["L:" + slug + ":" + lid];
    });
  }

  function saveLeader(t, lid) {
    return enqueue(function () { return writeLeader(t, lid); });
  }

  async function writeLeader(t, lid) {
    var l = t.leaders[lid];
    if (!l) return;
    var tu = teamUuid[t.id];
    var leaderPid = l.personId || lid;
    var prevIds = synced["L:" + t.id + ":" + lid] || [];
    var curIds = l.disciples.map(function (d) { return d.id; });
    var gone = prevIds.filter(function (id) { return curIds.indexOf(id) < 0; });
    if (gone.length) {
      await run(sb.from("discipleships").delete().in("id", gone));
      gone.forEach(function (id) { delete synced["D:" + id]; });
    }
    for (var i = 0; i < l.disciples.length; i++) await saveDisciple(tu, leaderPid, l.disciples[i], i);
    synced["L:" + t.id + ":" + lid] = curIds;
  }

  async function saveDisciple(tu, leaderPid, d, position) {
    var prev = synced["D:" + d.id];
    if (!prev) {
      d.personId = d.personId || crypto.randomUUID();
      await ensurePerson(d.personId, d.name);
      await run(sb.from("discipleships").insert({
        id: d.id, team_id: tu, kind: "resource", leader_id: leaderPid, disciple_id: d.personId, position: position
      }));
      prev = { name: d.name, discipling: [], fightingFor: [], meetings: [], competencies: {}, checkins: [], reports: [] };
    }
    if (prev.name !== d.name) await run(sb.from("people").update({ full_name: d.name }).eq("id", d.personId));

    await saveRelations(tu, d, prev, "discipling", "core");
    await saveRelations(tu, d, prev, "fightingFor", "fighting_for");
    await saveMeetings(d, prev);
    await saveCompetencies(d, prev);
    await saveReports(d, prev);
    await saveCheckins(d, prev);
    synced["D:" + d.id] = clone(d);
  }

  async function saveRelations(tu, d, prev, field, kind) {
    var before = {}, now = {};
    (prev[field] || []).forEach(function (x) { before[x.id] = x; });
    var items = d[field] || [];
    items.forEach(function (x) { now[x.id] = x; });
    for (var i = 0; i < items.length; i++) {
      var x = items[i], was = before[x.id];
      if (!was) {
        await ensurePerson(x.id, x.name);
        // Putting someone back on a list they were taken off brings back their row and its history.
        await run(sb.from("discipleships").upsert({
          team_id: tu, kind: kind, leader_id: d.personId, disciple_id: x.id,
          added_on: x.addedAt || null, position: i
        }, { onConflict: "team_id,kind,leader_id,disciple_id", ignoreDuplicates: true }));
        // The row's id is the discipleship profile's key; read it back (it may have existed already).
        var got = await run(sb.from("discipleships").select("id, removed_on")
          .eq("team_id", tu).eq("kind", kind).eq("leader_id", d.personId).eq("disciple_id", x.id));
        if (got[0]) {
          x.ds = got[0].id;
          if (got[0].removed_on) await run(sb.from("discipleships").update({ removed_on: null }).eq("id", got[0].id));
        }
      } else if (was.name !== x.name) {
        await run(sb.from("people").update({ full_name: x.name }).eq("id", x.id));
      }
    }
    var gone = Object.keys(before).filter(function (id) { return !now[id]; });
    if (gone.length && kind === "core") {
      // Taken off the discipling list: kept, with its profile, in case they come back.
      var today = new Date(), iso = today.getFullYear() + "-" + String(today.getMonth() + 1).padStart(2, "0") + "-" + String(today.getDate()).padStart(2, "0");
      await run(sb.from("discipleships").update({ removed_on: iso })
        .eq("team_id", tu).eq("kind", kind).eq("leader_id", d.personId).in("disciple_id", gone));
    } else if (gone.length) {
      await run(sb.from("discipleships").delete()
        .eq("team_id", tu).eq("kind", kind).eq("leader_id", d.personId).in("disciple_id", gone));
    }
  }

  async function saveMeetings(d, prev) {
    var before = {};
    (prev.meetings || []).forEach(function (m) { before[m.id] = m; });
    var changed = (d.meetings || []).filter(function (m) { return !same(before[m.id], m); });
    if (changed.length) {
      await run(sb.from("meetings").upsert(changed.map(function (m) {
        return { id: m.id, discipleship_id: d.id, met_on: m.date, topic: m.topic || "", report_week: m.rw || null };
      }), { onConflict: "id" }));
    }
    var keep = {};
    (d.meetings || []).forEach(function (m) { keep[m.id] = 1; });
    var gone = Object.keys(before).filter(function (id) { return !keep[id]; });
    if (gone.length) await run(sb.from("meetings").delete().in("id", gone));
  }

  async function saveCompetencies(d, prev) {
    var before = prev.competencies || {}, now = d.competencies || {};
    var up = Object.keys(now).filter(function (k) { return before[k] !== now[k]; });
    if (up.length) {
      await run(sb.from("competency_completions").upsert(up.map(function (k) {
        return { discipleship_id: d.id, competency: k, completed_on: now[k] };
      }), { onConflict: "discipleship_id,competency" }));
    }
    var gone = Object.keys(before).filter(function (k) { return !(k in now); });
    if (gone.length) await run(sb.from("competency_completions").delete().eq("discipleship_id", d.id).in("competency", gone));
  }

  async function saveReports(d, prev) {
    var before = {};
    (prev.reports || []).forEach(function (r) { before[r.w] = r; });
    var changed = (d.reports || []).filter(function (r) { return !same(before[r.w], r); });
    for (var i = 0; i < changed.length; i++) {
      var r = changed[i];
      var row = (await run(sb.from("reports").upsert({
        discipleship_id: d.id, week_of: r.w,
        met: typeof r.met === "boolean" ? r.met : null,
        topic_type: nn(r.ct), topic: r.ct ? nn(r.cx) : null,
        jesus_count: r.jesus != null ? r.jesus : null,
        church: typeof r.ch === "boolean" ? r.ch : null,
        rating: r.rate != null ? r.rate : null,
        rating_missed: !!r.rna,
        workflow_moves: r.wfm || [],
        fighting_for_count: r.fg != null ? r.fg : null,
        meetings_count: r.hm != null ? r.hm : null,
        legacy: !!r.h,
        submitted_at: r.at || null
      }, { onConflict: "discipleship_id,week_of" }).select("id")))[0];
      var was = before[r.w] || {};
      if (r.note || r.why || r.tk) {
        await run(sb.from("report_private").upsert({
          report_id: row.id, note: nn(r.note), rating_why: nn(r.why), legacy_talk: nn(r.tk)
        }, { onConflict: "report_id" }));
      } else if (was.note || was.why || was.tk) {
        await run(sb.from("report_private").delete().eq("report_id", row.id));
      }
    }
    var keep = {};
    (d.reports || []).forEach(function (r) { keep[r.w] = 1; });
    var gone = Object.keys(before).filter(function (w) { return !keep[w]; });
    if (gone.length) await run(sb.from("reports").delete().eq("discipleship_id", d.id).in("week_of", gone));
  }

  async function saveCheckins(d, prev) {
    var key = function (c) { return c.p + "|" + c.w; };
    var before = {};
    (prev.checkins || []).forEach(function (c) { before[key(c)] = c; });
    var changed = (d.checkins || []).filter(function (c) { return !same(before[key(c)], c); });
    for (var i = 0; i < changed.length; i++) {
      var c = changed[i];
      var row = (await run(sb.from("checkins").upsert({
        discipleship_id: d.id, person_id: c.p, week_of: c.w, topic_type: nn(c.t), topic: c.t ? nn(c.x) : null
      }, { onConflict: "discipleship_id,person_id,week_of" }).select("id")))[0];
      var was = before[key(c)] || {};
      if (c.n) await run(sb.from("checkin_notes").upsert({ checkin_id: row.id, note: c.n }, { onConflict: "checkin_id" }));
      else if (was.n) await run(sb.from("checkin_notes").delete().eq("checkin_id", row.id));
    }
    var keep = {};
    (d.checkins || []).forEach(function (c) { keep[key(c)] = 1; });
    var gone = Object.keys(before).filter(function (k) { return !keep[k]; });
    for (var j = 0; j < gone.length; j++) {
      var g = before[gone[j]];
      await run(sb.from("checkins").delete().eq("discipleship_id", d.id).eq("person_id", g.p).eq("week_of", g.w));
    }
  }

  // ---------- discipleship profiles (Core Group Leader Discipleship module) ----------
  // One per 'core' discipleship (CGL -> disciple): the CGL's meeting log, the Core Competencies they
  // have covered, and prayer requests / praise reports / other notes. Written straight through, not
  // diffed: the CGL writes their own; admins and the team's Resource Team Leaders may correct them.

  function profileMeetingRow(m) { return { id: m.id, date: m.met_on, topic: m.topic || "" }; }
  function profileNoteRow(n) { return { id: n.id, kind: n.kind, date: n.noted_on, body: n.body, at: n.created_at }; }
  function byDate(a, b) { return a.date < b.date ? -1 : a.date > b.date ? 1 : 0; }

  async function loadProfiles(ids) {
    var out = {};
    ids.forEach(function (id) { out[id] = { meetings: [], competencies: {}, notes: [], reported: [] }; });
    if (!ids.length) return out;
    var [meetRows, compRows, noteRows] = await Promise.all([
      allIn("disciple_meetings", "*", "discipleship_id", ids),
      allIn("disciple_competencies", "*", "discipleship_id", ids),
      allIn("disciple_notes", "*", "discipleship_id", ids)
    ]);
    // Weeks a Resource Leader Report says they met (weeks already in the log are left out).
    for (var i = 0; i < ids.length; i += 100) {
      (await run(sb.rpc("report_meetings", { ids: ids.slice(i, i + 100) })) || []).forEach(function (r) {
        if (out[r.discipleship_id]) out[r.discipleship_id].reported.push({ week: r.week_of, topic: r.topic || "", competency: r.competency || "", source: r.source });
      });
    }
    meetRows.forEach(function (m) { if (out[m.discipleship_id]) out[m.discipleship_id].meetings.push(profileMeetingRow(m)); });
    compRows.forEach(function (c) { if (out[c.discipleship_id]) out[c.discipleship_id].competencies[c.competency] = c.completed_on; });
    noteRows.forEach(function (n) { if (out[n.discipleship_id]) out[n.discipleship_id].notes.push(profileNoteRow(n)); });
    ids.forEach(function (id) { out[id].meetings.sort(byDate); out[id].notes.sort(byDate); });
    return out;
  }

  function addDiscipleMeeting(ds, m) {
    return enqueue(async function () {
      return profileMeetingRow((await run(sb.from("disciple_meetings").insert({
        discipleship_id: ds, met_on: m.date, topic: (m.topic || "").trim()
      }).select("*")))[0]);
    });
  }
  function updateDiscipleMeeting(id, m) {
    return enqueue(async function () {
      var row = (await run(sb.from("disciple_meetings").update({ met_on: m.date, topic: (m.topic || "").trim() }).eq("id", id).select("*")))[0];
      if (!row) throw new Error("That meeting couldn\u2019t be changed");
      return profileMeetingRow(row);
    });
  }
  function deleteDiscipleMeeting(id) {
    return enqueue(function () { return run(sb.from("disciple_meetings").delete().eq("id", id)); });
  }

  // date: when it was covered, or null to uncheck it.
  function setDiscipleCompetency(ds, key, date) {
    return enqueue(function () {
      if (!date) return run(sb.from("disciple_competencies").delete().eq("discipleship_id", ds).eq("competency", key));
      return run(sb.from("disciple_competencies").upsert({ discipleship_id: ds, competency: key, completed_on: date },
        { onConflict: "discipleship_id,competency" }));
    });
  }

  function addDiscipleNote(ds, n) {
    return enqueue(async function () {
      return profileNoteRow((await run(sb.from("disciple_notes").insert({
        discipleship_id: ds, kind: n.kind, noted_on: n.date, body: n.body.trim()
      }).select("*")))[0]);
    });
  }
  function updateDiscipleNote(id, n) {
    return enqueue(async function () {
      var row = (await run(sb.from("disciple_notes").update({ kind: n.kind, noted_on: n.date, body: n.body.trim() }).eq("id", id).select("*")))[0];
      if (!row) throw new Error("That note couldn\u2019t be changed");
      return profileNoteRow(row);
    });
  }
  function deleteDiscipleNote(id) {
    return enqueue(function () { return run(sb.from("disciple_notes").delete().eq("id", id)); });
  }

  // ---------- spiritual milestones ----------

  function milestoneRow(m) {
    return {
      id: m.id, date: m.occurred_on, name: m.person_name, kind: m.kind, event: m.event, notes: m.notes || "",
      reporterId: m.reported_by_person, reporter: m.reporter ? m.reporter.full_name : "",
      pcoId: m.pco_person_id || "", pcoName: m.pco_person_name || "",
      pcoSynced: !!m.pco_synced_at, pcoError: m.pco_sync_error || ""
    };
  }

  // campus breaks, when Trellis pauses its stats: [{ name, from, to }] (ISO dates, inclusive).
  async function loadBreaks() {
    var rows = await run(sb.from("academic_breaks").select("name, starts_on, ends_on").order("starts_on"));
    return rows.map(function (b) { return { name: b.name, from: b.starts_on, to: b.ends_on }; });
  }
  async function loadMilestones() {
    var rows = await all(function () {
      return sb.from("milestones").select("*, reporter:reported_by_person(full_name)").order("occurred_on", { ascending: false });
    });
    return rows.map(milestoneRow);
  }

  async function addMilestone(m) {
    var row = (await run(sb.from("milestones").insert({
      occurred_on: m.date, person_name: m.name.trim(), kind: m.kind, event: m.event.trim(), notes: nn((m.notes || "").trim()),
      pco_person_id: m.pcoId || null, pco_person_name: m.pcoId ? (m.pcoName || null) : null
    }).select("*, reporter:reported_by_person(full_name)")))[0];
    return milestoneRow(row);
  }

  // Saves an edit. If the record is linked to Planning Center, decides what Planning Center needs:
  // a new person or kind is sent again (the caller undoes the old change first, with
  // undoMilestone); new details on a salvation or healing rewrite the existing note; baptism
  // details don't matter to Planning Center.
  async function updateMilestone(id, m, prev) {
    var pcoId = m.pcoId || "";
    var patch = {
      occurred_on: m.date, person_name: m.name.trim(), kind: m.kind, event: m.event.trim(), notes: nn((m.notes || "").trim()),
      pco_person_id: pcoId || null, pco_person_name: pcoId ? (m.pcoName || null) : null
    };
    var isNote = m.kind === "salvation" || m.kind === "healing";
    var detailsChanged = m.date !== prev.date || m.event.trim() !== prev.event || (m.notes || "").trim() !== (prev.notes || "");
    if (pcoId !== (prev.pcoId || "") || m.kind !== prev.kind) {
      patch.pco_synced_at = null; patch.pco_sync_error = null; patch.pco_note_id = null; patch.pco_field_set = false;
    } else if (pcoId && isNote && detailsChanged) {
      patch.pco_synced_at = null; patch.pco_sync_error = null;
    }
    var row = (await run(sb.from("milestones").update(patch).eq("id", id)
      .select("*, reporter:reported_by_person(full_name)")))[0];
    if (!row) throw new Error("That milestone couldn\u2019t be changed");
    return milestoneRow(row);
  }

  function deleteMilestone(id) {
    return run(sb.from("milestones").delete().eq("id", id));
  }

  // Planning Center People (supabase/functions/pco-people): the report form's person picker, and
  // updating the person's profile once a linked milestone is saved.
  async function callPeople(body) {
    var r = await sb.functions.invoke("pco-people", { body: body });
    if (r.error) {
      var msg = r.error.message;
      try { var b = await r.error.context.json(); if (b && b.error) msg = b.error; } catch (e) {}
      throw new Error(msg);
    }
    return r.data;
  }
  function searchPco(q) { return callPeople({ action: "search", q: q }).then(function (d) { return d.people || []; }); }
  // The Trellis person for someone picked from Planning Center search: { id, name }, created and
  // linked if Trellis doesn't have them yet. Lets a list reuse the same person instead of a copy.
  async function pcoPerson(pcoId) {
    var p = await callPeople({ action: "person", pcoId: String(pcoId) });
    known[p.id] = true;
    return p;
  }
  // The search bar (admins, staff, RTLs): discipleship profiles whose name matches, anywhere this school
  // year, each with whether the signed-in user may open it. [{ kind: "cgl"|"member", ds, person,
  // discipledBy, team, canOpen }]
  async function findProfiles(q) {
    return ((await run(sb.rpc("find_discipleship_profiles", { q: q }))) || []).map(function (r) {
      return { kind: r.kind, ds: r.ds, person: r.person, discipledBy: r.discipled_by, team: r.team, canOpen: !!r.can_open };
    });
  }
  // Link someone already in Trellis (added by name) to their Planning Center profile.
  function linkPersonToPco(personId, pcoId) { return run(sb.rpc("link_person_to_pco", { pid: personId, pco_id: String(pcoId) })); }
  function pushMilestone(id) { return callPeople({ action: "push", id: id }); }
  // What Planning Center holds on someone's Spiritual Milestones tab and in their Spiritual Milestones
  // notes (not the notes Trellis itself wrote): { fields: [{ kind, label, value }], notes: [{ id, date, text }] }
  function pcoMilestones(pcoId) { return callPeople({ action: "milestones", pcoId: String(pcoId) }); }

  // Planning Center profiles created since the school year's new_profiles_since (Spring Commencement),
  // from pco-sync; admins only. [{ pco, name, created }]
  async function loadNewProfiles() {
    var rows = await all(function () { return sb.from("pco_new_profiles").select("pco_person_id, name, created_at").order("created_at").order("pco_person_id"); });
    return rows.map(function (r) { return { pco: r.pco_person_id, name: r.name, created: r.created_at }; });
  }

  // Sunday leader meetings from Planning Center (pco-sync): Resource Team Meetings and the Sunday
  // Reset / ReLAUNCH. { events: [{ id, kind, name, group, date }], att: { pcoPersonId: { eventId: present } } }
  // Attendance comes back only for people the signed-in user may see.
  async function loadLeaderMeetings() {
    var evs = await all(function () { return sb.from("leader_events").select("*").order("held_on", { ascending: false }); });
    var rows = await all(function () { return sb.from("leader_attendance").select("event_id, pco_person_id, present").order("event_id").order("pco_person_id"); });
    var att = {};
    rows.forEach(function (r) { (att[r.pco_person_id] = att[r.pco_person_id] || {})[r.event_id] = r.present; });
    return {
      events: evs.map(function (e) { return { id: e.external_id, kind: e.kind, name: e.name, group: e.group_name, date: e.held_on }; }),
      att: att
    };
  }
  // Reverses what pushMilestone did: deletes the note Trellis made, or unticks a box Trellis ticked.
  function undoMilestone(id) { return callPeople({ action: "undo", id: id }); }

  // ---------- Planning Center Workflows (filled nightly by pco-sync) ----------

  // Open "New Contact" and "Inactive Members" cards, by the Trellis person id of the CGL each is
  // assigned to. Row-level security returns only the cards of CGLs the signed-in user can see.
  async function loadWorkflow() {
    var cards = await run(sb.from("workflow_cards").select("*"));
    var ids = {};
    cards.forEach(function (c) { ids[c.assignee_pco_id] = 1; });
    var who = {};
    (await allIn("people", "id, pco_person_id", "pco_person_id", Object.keys(ids))).forEach(function (p) { who[p.pco_person_id] = p.id; });
    var out = {};
    cards.forEach(function (c) {
      var pid = who[c.assignee_pco_id];
      if (!pid) return;
      (out[pid] = out[pid] || []).push({
        card: c.id, name: c.person_name, workflow: c.workflow === "inactive" ? "Inactive Members" : c.workflow === "new_contact" ? "New Contact" : c.workflow,
        step: c.step_name || "", n: c.step_number, of: c.step_count, snoozed: c.stage === "snoozed",
        moved: c.moved_at, last: c.last_change_at || c.moved_at, synced: c.synced_at
      });
    });
    return out;
  }

  // ---------- Planning Center sync (supabase/functions/pco-sync) ----------

  async function lastSync() {
    var rows = await run(sb.from("sync_runs").select("started_at, finished_at, ok, error, summary")
      .eq("job", "pco").eq("dry_run", false).order("id", { ascending: false }).limit(1));
    return rows[0] || null;
  }

  async function runSync() {
    var r = await sb.functions.invoke("pco-sync", { body: { source: "app" } });
    if (r.error) {
      var msg = r.error.message;
      try { var body = await r.error.context.json(); if (body && body.error) msg = body.error; } catch (e) {}
      throw new Error(msg);
    }
    return r.data;
  }

  // ---------- ministry settings (public.ministry_settings; web/ministry.js holds the defaults) ----------

  // Readable before sign-in, so the sign-in page carries the ministry's name.
  async function loadSettings() {
    var rows = await run(sb.from("ministry_settings").select("settings").eq("id", 1));
    return rows[0] ? rows[0].settings : null;
  }
  // Admins only (row-level security). Stores what differs from web/ministry.js.
  async function saveSettings(settings) {
    await run(sb.from("ministry_settings").upsert({ id: 1, settings: settings || {} }, { onConflict: "id" }));
  }

  // ---------- Report an issue: saved in issue_reports; admins read them on Settings ----------

  // { summary, details, page, userAgent } -> { ok, id }
  async function reportIssue(report) {
    var me = await run(sb.rpc("current_person_id"));
    var row = (await run(sb.from("issue_reports").insert({
      person_id: me, summary: String(report.summary || "").trim().slice(0, 200), details: String(report.details || "").slice(0, 5000),
      page: report.page || "", user_agent: report.userAgent || ""
    }).select("id")))[0];
    return { ok: true, id: row && row.id };
  }
  async function loadIssues() {
    var rows = await run(sb.from("issue_reports").select("id, reported_at, summary, details, page, person:person_id(full_name)").order("reported_at", { ascending: false }).limit(200));
    return rows.map(function (r) { return { id: r.id, at: r.reported_at, summary: r.summary, details: r.details, page: r.page, reporter: r.person ? r.person.full_name : "" }; });
  }

  // ---------- staff development ----------
  // Row-level security returns only what the signed-in user may see: admins see every staff member;
  // anyone else sees their own profile, plus the meeting logs of staff they disciple.

  function staffRow(s) {
    return {
      id: s.person_id, status: s.status, active: s.active, position: s.position,
      apest: s.apest || [], wgGenius: s.wg_genius || [], wgCompetency: s.wg_competency || [],
      wgFrustration: s.wg_frustration || [], strengths: s.strengths || [], enneagram: s.enneagram || ""
    };
  }
  // Quick picks for the Team Map's "Build a team": functions and the Visionary-Integrator pairing.
  // [{ id, name, kind: "function"|"vi", members: [person id] }] in order.
  async function loadTeamFunctions() {
    return ((await run(sb.from("team_functions").select("*").order("position").order("name"))) || []).map(function (r) {
      return { id: r.id, name: r.name, kind: r.kind, members: r.members || [] };
    });
  }
  // Admins: add (no id) or change one; returns it as saved.
  async function saveTeamFunction(f) {
    var row = { name: f.name, kind: f.kind || "function", members: f.members || [], position: f.position || 0, updated_at: new Date().toISOString() };
    var q = f.id ? sb.from("team_functions").update(row).eq("id", f.id) : sb.from("team_functions").insert(row);
    var r = (await run(q.select("*")))[0];
    return { id: r.id, name: r.name, kind: r.kind, members: r.members || [] };
  }
  function deleteTeamFunction(id) { return run(sb.from("team_functions").delete().eq("id", id)); }

  // Every active staff member's assessments, for the Staff Team Map (staff and admins).
  async function loadTeamMap() {
    return ((await run(sb.rpc("staff_team_map"))) || []).map(function (r) {
      return { id: r.person_id, name: r.name, apest: r.apest || [], wgGenius: r.wg_genius || [], wgCompetency: r.wg_competency || [],
        wgFrustration: r.wg_frustration || [], strengths: r.strengths || [], enneagram: r.enneagram || "" };
    });
  }
  function staffReportRow(r) {
    var x = { id: r.id, w: r.week_of, at: r.submitted_at };
    if (r.cohort_event !== null) x.cohort = r.cohort_event;
    if (r.touch !== null) x.touch = r.touch;
    if (r.sabbath !== null) x.sabbath = r.sabbath;
    if (r.church !== null && r.church !== undefined) x.church = r.church;
    if (r.jesus_days !== null) x.jesus = r.jesus_days;
    if (r.availability !== null) x.avail = r.availability;
    if (r.rating !== null) x.rate = r.rating;
    if (r.rating_missed) x.rna = true;
    if (r.rating_why) x.why = r.rating_why;
    if (r.legacy) x.h = 1;
    return x;
  }
  function staffMeetingRow(m) {
    return { id: m.id, discipler: m.discipler_id, staff: m.staff_id, date: m.met_on, notes: m.notes || "" };
  }
  function goalRow(g) {
    return { id: g.id, staffId: g.staff_id, quarter: g.quarter, kind: g.kind, goal: g.goal, status: g.status, note: g.note || "", position: g.position };
  }
  function push(map, key, v) { (map[key] = map[key] || []).push(v); }

  async function loadStaff() {
    var [staffRows, pairRows, repRows, meetRows, goalRows] = await Promise.all([
      all(function () { return sb.from("staff").select("*").order("position"); }),
      all(function () { return sb.from("staff_disciplers").select("discipler_id, staff_id"); }),
      all(function () { return sb.from("staff_reports").select("*").order("week_of"); }),
      all(function () { return sb.from("staff_meetings").select("*").order("met_on"); }),
      all(function () { return sb.from("staff_goals").select("*").order("quarter").order("position"); })
    ]);
    var ids = {};
    staffRows.forEach(function (s) { ids[s.person_id] = 1; });
    pairRows.forEach(function (p) { ids[p.discipler_id] = 1; ids[p.staff_id] = 1; });
    var names = {};
    (await allIn("people", "id, full_name", "id", Object.keys(ids))).forEach(function (p) { names[p.id] = p.full_name; });

    var reportsFrom = await run(sb.rpc("staff_reports_start"));
    var studentRows = await run(sb.rpc("staff_students"));
    var out = { staff: {}, order: [], names: names, reportsFrom: reportsFrom || null, pairs: [], reports: {}, meetings: [], goals: {} };
    staffRows.forEach(function (s) {
      var x = staffRow(s); x.name = names[s.person_id] || "";
      out.staff[x.id] = x; out.order.push(x.id);
    });
    out.pairs = pairRows.map(function (p) { return { discipler: p.discipler_id, staff: p.staff_id }; });
    repRows.forEach(function (r) { push(out.reports, r.staff_id, staffReportRow(r)); });
    out.meetings = meetRows.map(staffMeetingRow);
    goalRows.forEach(function (g) { push(out.goals, g.staff_id, goalRow(g)); });
    // Students each staff member disciples: CGLs they lead (resource) and students they disciple (core).
    out.students = {};
    (studentRows || []).forEach(function (s) { push(out.students, s.staff_id, { id: s.student_id, name: s.student, kind: s.kind, team: s.team }); });
    return out;
  }

  // One staff report, saved as the form is filled in. r uses staffReportRow's short keys.
  function saveStaffReport(staffId, r) {
    return enqueue(async function () {
      var row = (await run(sb.from("staff_reports").upsert({
        staff_id: staffId, week_of: r.w,
        cohort_event: typeof r.cohort === "boolean" ? r.cohort : null,
        touch: typeof r.touch === "boolean" ? r.touch : null,
        sabbath: typeof r.sabbath === "boolean" ? r.sabbath : null,
        church: typeof r.church === "boolean" ? r.church : null,
        jesus_days: r.jesus != null ? r.jesus : null,
        availability: r.avail != null ? r.avail : null,
        rating: r.rate != null ? r.rate : null,
        rating_missed: !!r.rna,
        rating_why: nn((r.why || "").trim()),
        submitted_at: r.at || null
      }, { onConflict: "staff_id,week_of" }).select("*")))[0];
      return staffReportRow(row);
    });
  }

  async function addStaffMeeting(m) {
    return staffMeetingRow((await run(sb.from("staff_meetings").insert({
      discipler_id: m.discipler, staff_id: m.staff, met_on: m.date, notes: (m.notes || "").trim()
    }).select("*")))[0]);
  }
  async function updateStaffMeeting(id, m) {
    var row = (await run(sb.from("staff_meetings").update({ met_on: m.date, notes: (m.notes || "").trim() }).eq("id", id).select("*")))[0];
    if (!row) throw new Error("That meeting couldn’t be changed");
    return staffMeetingRow(row);
  }
  function deleteStaffMeeting(id) { return run(sb.from("staff_meetings").delete().eq("id", id)); }

  async function saveGoal(g) {
    var row = { staff_id: g.staffId, quarter: g.quarter, kind: g.kind || "rock", goal: g.goal.trim(), status: g.status || "open", note: nn((g.note || "").trim()), position: g.position || 0 };
    if (g.id) row.id = g.id;
    return goalRow((await run(sb.from("staff_goals").upsert(row, { onConflict: "id" }).select("*")))[0]);
  }
  function deleteGoal(id) { return run(sb.from("staff_goals").delete().eq("id", id)); }

  // The profile fields a staff member keeps themself (assessments and notes), or an admin's status change.
  async function saveStaffProfile(id, p) {
    var patch = {};
    if ("apest" in p) patch.apest = p.apest;
    if ("wgGenius" in p) patch.wg_genius = p.wgGenius;
    if ("wgCompetency" in p) patch.wg_competency = p.wgCompetency;
    if ("wgFrustration" in p) patch.wg_frustration = p.wgFrustration;
    if ("strengths" in p) patch.strengths = p.strengths;
    if ("enneagram" in p) patch.enneagram = nn(p.enneagram);
    if ("status" in p) patch.status = p.status;
    var row = (await run(sb.from("staff").update(patch).eq("person_id", id).select("*")))[0];
    if (!row) throw new Error("That profile couldn’t be changed");
    return staffRow(row);
  }

  window.TrellisDB = {
    init: init, session: session, sendCode: sendCode, verifyCode: verifyCode, signOut: signOut, onSignIn: onSignIn,
    whoAmI: whoAmI, load: load,
    saveTeam: saveTeam, removeTeam: removeTeam,
    createLeader: createLeader, removeLeader: removeLeader, saveLeader: saveLeader,
    lastSync: lastSync, runSync: runSync, loadWorkflow: loadWorkflow, reportIssue: reportIssue, loadIssues: loadIssues,
    loadSettings: loadSettings, saveSettings: saveSettings,
    loadProfiles: loadProfiles, addDiscipleMeeting: addDiscipleMeeting, updateDiscipleMeeting: updateDiscipleMeeting,
    deleteDiscipleMeeting: deleteDiscipleMeeting, setDiscipleCompetency: setDiscipleCompetency,
    addDiscipleNote: addDiscipleNote, updateDiscipleNote: updateDiscipleNote, deleteDiscipleNote: deleteDiscipleNote,
    loadBreaks: loadBreaks, loadMilestones: loadMilestones, addMilestone: addMilestone, updateMilestone: updateMilestone, deleteMilestone: deleteMilestone,
    searchPco: searchPco, pushMilestone: pushMilestone, pcoMilestones: pcoMilestones, loadLeaderMeetings: loadLeaderMeetings, loadNewProfiles: loadNewProfiles, undoMilestone: undoMilestone,
    pcoPerson: pcoPerson, linkPersonToPco: linkPersonToPco, findProfiles: findProfiles,
    loadStaff: loadStaff, loadTeamMap: loadTeamMap, loadTeamFunctions: loadTeamFunctions, saveTeamFunction: saveTeamFunction, deleteTeamFunction: deleteTeamFunction, saveStaffReport: saveStaffReport,
    addStaffMeeting: addStaffMeeting, updateStaffMeeting: updateStaffMeeting, deleteStaffMeeting: deleteStaffMeeting,
    saveGoal: saveGoal, deleteGoal: deleteGoal, saveStaffProfile: saveStaffProfile
  };
})();
