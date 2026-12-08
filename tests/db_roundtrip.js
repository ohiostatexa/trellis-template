// Round-trip test for web/db.js against an in-memory stand-in for the Supabase client.
// Run from the repo root with macOS's JavaScriptCore:
//   /System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc tests/db_roundtrip.js
// (or any JS engine with readFile/load; node: replace load() with require()).
var window = globalThis;
var n = 0;
var crypto = { randomUUID: function () { n++; return "00000000-0000-4000-8000-" + String(n).padStart(12, "0"); } };
globalThis.crypto = crypto;

// ---------- fake database ----------
var T = {};
var KEYS = {
  seasons: ["id"], people: ["id"], teams: ["id"], team_leads: ["team_id", "person_id"],
  discipleships: ["id"], meetings: ["id"], competency_completions: ["discipleship_id", "competency"],
  reports: ["id"], report_private: ["report_id"], checkins: ["id"], checkin_notes: ["checkin_id"],
  core_groups: ["id"], core_group_members: ["id"], core_group_events: ["id"],
  core_group_attendance: ["event_id", "member_id"], visitors: ["id"], milestones: ["id"], cgl_disciplers: ["discipleship_id", "person_id"],
  staff: ["person_id"], staff_disciplers: ["discipler_id", "staff_id"],
  disciple_meetings: ["id"], disciple_competencies: ["discipleship_id", "competency"], disciple_notes: ["id"]
};
var CASCADE = { // child table -> [fk column, parent table]
  team_leads: [["team_id", "teams"]], discipleships: [["team_id", "teams"]],
  meetings: [["discipleship_id", "discipleships"]], competency_completions: [["discipleship_id", "discipleships"]],
  reports: [["discipleship_id", "discipleships"]], report_private: [["report_id", "reports"]],
  checkins: [["discipleship_id", "discipleships"]], checkin_notes: [["checkin_id", "checkins"]],
  core_groups: [["team_id", "teams"]], core_group_members: [["core_group_id", "core_groups"]],
  core_group_events: [["core_group_id", "core_groups"]],
  core_group_attendance: [["event_id", "core_group_events"], ["member_id", "core_group_members"]],
  visitors: [["team_id", "teams"]],
  disciple_meetings: [["discipleship_id", "discipleships"]], disciple_competencies: [["discipleship_id", "discipleships"]],
  disciple_notes: [["discipleship_id", "discipleships"]]
};
var writes = [];
var RPC_CGL_TEAMS = [];
var REPORT_MEETINGS = [{ discipleship_id: "ds2", week_of: "2026-09-13", topic: "coffee", competency: null, source: "checkin" }];
Object.keys(KEYS).forEach(function (k) { T[k] = []; });

function cascade(table, gone) {
  Object.keys(CASCADE).forEach(function (child) {
    CASCADE[child].forEach(function (fk) {
      if (fk[1] !== table) return;
      var ids = gone.map(function (r) { return r.id; });
      var dead = T[child].filter(function (r) { return ids.indexOf(r[fk[0]]) >= 0; });
      if (!dead.length) return;
      T[child] = T[child].filter(function (r) { return dead.indexOf(r) < 0; });
      cascade(child, dead);
    });
  });
}

function Q(table) {
  this.table = table; this.filters = []; this.op = "select"; this.payload = null;
  this.opts = {}; this.ret = false; this.rng = null; this.ord = null;
}
Q.prototype.select = function () { if (this.op === "select") this.op = "select"; else this.ret = true; return this; };
Q.prototype.eq = function (c, v) { this.filters.push(function (r) { return r[c] === v; }); return this; };
Q.prototype.is = function (c, v) { this.filters.push(function (r) { return (r[c] == null) === (v === null); }); return this; };
Q.prototype.in = function (c, vs) { this.filters.push(function (r) { return vs.indexOf(r[c]) >= 0; }); return this; };
Q.prototype.order = function (c) { this.ord = c; return this; };
Q.prototype.range = function (a, b) { this.rng = [a, b]; return this; };
Q.prototype.insert = function (rows) { this.op = "insert"; this.payload = rows; return this; };
Q.prototype.upsert = function (rows, o) { this.op = "upsert"; this.payload = rows; this.opts = o || {}; return this; };
Q.prototype.update = function (obj) { this.op = "update"; this.payload = obj; return this; };
Q.prototype.delete = function () { this.op = "delete"; return this; };
Q.prototype.match = function (r) { return this.filters.every(function (f) { return f(r); }); };
Q.prototype.exec = function () {
  var t = this.table, self = this, rows = T[t];
  if (this.op === "select") {
    var out = rows.filter(function (r) { return self.match(r); });
    if (this.ord) out.sort(function (a, b) { return a[self.ord] - b[self.ord]; });
    if (this.rng) out = out.slice(this.rng[0], this.rng[1] + 1);
    return JSON.parse(JSON.stringify(out));
  }
  writes.push(t + ":" + this.op);
  if (this.op === "delete") {
    var gone = rows.filter(function (r) { return self.match(r); });
    T[t] = rows.filter(function (r) { return gone.indexOf(r) < 0; });
    cascade(t, gone);
    return null;
  }
  if (this.op === "update") {
    var hit = rows.filter(function (r) { return self.match(r); });
    hit.forEach(function (r) { Object.assign(r, self.payload); });
    return this.ret ? JSON.parse(JSON.stringify(hit)) : null;
  }
  var list = Array.isArray(this.payload) ? this.payload : [this.payload];
  var conflict = (this.opts.onConflict || KEYS[t].join(",")).split(",");
  var result = [];
  list.forEach(function (row) {
    var hit = T[t].filter(function (r) { return conflict.every(function (c) { return r[c] === row[c]; }); })[0];
    if (hit && self.op === "insert") { var e = new Error("duplicate key in " + t); e.code = "23505"; throw e; }
    if (hit) { if (!self.opts.ignoreDuplicates) Object.assign(hit, row); result.push(hit); return; }
    var fresh = Object.assign({}, row);
    if (KEYS[t][0] === "id" && !fresh.id) fresh.id = crypto.randomUUID();
    T[t].push(fresh); result.push(fresh);
  });
  return this.ret ? JSON.parse(JSON.stringify(result)) : null;
};
Q.prototype.then = function (ok, bad) {
  var r;
  try { r = { data: this.exec(), error: null }; } catch (e) { r = { data: null, error: e }; }
  return Promise.resolve(r).then(ok, bad);
};

window.supabase = {
  createClient: function () {
    return {
      from: function (t) { return new Q(t); },
      rpc: function (name, args) {
        var data = name === "cgl_teams" ? RPC_CGL_TEAMS
          : name === "report_meetings" ? REPORT_MEETINGS.filter(function (r) { return args.ids.indexOf(r.discipleship_id) >= 0; })
          : "p-admin";
        return Promise.resolve({ data: data, error: null });
      },
      auth: {}
    };
  }
};

// ---------- fixture ----------
function seed() {
  T.seasons.push({ id: "s1", name: "Fall 2026", is_current: true });
  [["p-admin", "Jordan Avery", true], ["p-lead", "Casey", false], ["p-cgl", "Sam", false], ["p-kid", "Ava Martinez", false]]
    .forEach(function (p) { T.people.push({ id: p[0], full_name: p[1], is_admin: p[2] }); });
  T.people.filter(function (p) { return p.id === "p-kid"; })[0].pco_person_id = "901";
  T.teams.push({ id: "t1", season_id: "s1", slug: "casey-drew", name: "Casey & Drew’s Resource Team", color_key: "green", pairings: [["Sam"]], position: 0 });
  T.team_leads.push({ team_id: "t1", person_id: "p-lead", position: 0 });
  T.discipleships.push({ id: "ds1", team_id: "t1", kind: "resource", leader_id: "p-lead", disciple_id: "p-cgl", position: 0 });
  T.discipleships.push({ id: "ds2", team_id: "t1", kind: "core", leader_id: "p-cgl", disciple_id: "p-kid", added_on: "2026-09-16", position: 0 });
  T.meetings.push({ id: "m1", discipleship_id: "ds1", met_on: "2026-09-16", topic: "Identity in Christ", report_week: "2026-09-06" });
  T.competency_completions.push({ discipleship_id: "ds1", competency: "Identity in Christ", completed_on: "2026-09-16" });
  T.reports.push({ id: "r1", discipleship_id: "ds1", week_of: "2026-09-06", met: true, topic_type: "c", topic: "Identity in Christ",
    jesus_count: 5, rating: 7, fighting_for_count: 2, meetings_count: 1, legacy: true });
  T.report_private.push({ report_id: "r1", note: "a private note", rating_why: "busy week", legacy_talk: null });
  T.checkins.push({ id: "c1", discipleship_id: "ds1", person_id: "p-kid", week_of: "2026-09-13", topic_type: null, topic: null });
  T.checkin_notes.push({ checkin_id: "c1", note: "coffee" });
  T.core_groups.push({ id: "g1", team_id: "t1", external_id: "100", name: "Sam’s group", meets_when: "Mondays", leader_keys: ["naomie"] });
  T.core_group_members.push({ id: "gm1", core_group_id: "g1", external_id: "900", name: "Sam", role: "leader" });
  T.core_group_members.push({ id: "gm2", core_group_id: "g1", external_id: "901", name: "Ava Martinez", role: "member" });
  T.core_group_events.push({ id: "ge1", core_group_id: "g1", external_id: "5000", held_on: "2026-09-14", visitor_count: 1 });
  T.core_group_attendance.push({ event_id: "ge1", member_id: "gm1", present: true });
  T.core_group_attendance.push({ event_id: "ge1", member_id: "gm2", present: false });
  T.visitors.push({ id: "v1", team_id: "t1", group_label: "Sam", week_of: "2026-09-13", met: true, visitor_count: 3 });
  T.disciple_meetings.push({ id: "dm1", discipleship_id: "ds2", met_on: "2026-10-20", topic: "Identity in Christ" });
  T.disciple_meetings.push({ id: "dm0", discipleship_id: "ds2", met_on: "2026-10-06", topic: "The Gospel" });
  T.disciple_competencies.push({ discipleship_id: "ds2", competency: "identity-in-christ", completed_on: "2026-10-20" });
  T.disciple_notes.push({ id: "dn1", discipleship_id: "ds2", kind: "prayer", noted_on: "2026-10-20", body: "exams", created_at: "2026-10-20T12:00:00Z" });
}

// ---------- assertions ----------
var failed = 0, passed = 0;
function check(name, cond, got) {
  if (cond) { passed++; } else { failed++; print("FAIL " + name + (got !== undefined ? "  got " + JSON.stringify(got) : "")); }
}
function canon(x) {
  if (Array.isArray(x)) return x.map(canon).sort(function (a, b) { return JSON.stringify(a) < JSON.stringify(b) ? -1 : 1; });
  if (x && typeof x === "object") { var o = {}; Object.keys(x).sort().forEach(function (k) { o[k] = canon(x[k]); }); return o; }
  return x;
}

load("web/db.js");
var DB = window.TrellisDB;
DB.init("http://fake", "key");
seed();

(async function () {
  var me = await DB.whoAmI();
  check("whoAmI admin", me && me.isAdmin && me.name === "Jordan Avery" && me.disciplerOf.length === 0, me);
  T.cgl_disciplers.push({ discipleship_id: "ds1", person_id: "p-admin" });
  check("whoAmI lists CGLs this person disciples", (await DB.whoAmI()).disciplerOf[0] === "ds1");
  T.cgl_disciplers = [];
  check("whoAmI: not staff by default", me.isStaff === false && me.staffDisciples.length === 0, me);
  T.staff.push({ person_id: "p-admin", active: true });
  T.staff_disciplers.push({ discipler_id: "p-admin", staff_id: "p-lead" });
  me = await DB.whoAmI();
  check("whoAmI: on staff, and who they disciple on staff", me.isStaff && me.staffDisciples[0] === "p-lead", me);
  T.staff = []; T.staff_disciplers = [];
  check("whoAmI: not a CGL by default", me.cglTeams.length === 0, me);
  RPC_CGL_TEAMS = [{ team_id: "t1" }];
  check("whoAmI lists the teams this person is a CGL on", (await DB.whoAmI()).cglTeams[0] === "t1");
  RPC_CGL_TEAMS = [];

  var data = await DB.load();
  var t = data.teams["casey-drew"];
  check("season", data.season.name === "Fall 2026");
  check("team mapped", t && t.colorKey === "green" && t.pairings[0][0] === "Sam", t);
  var l = t.leaders["p-lead"], d = l && l.disciples[0];
  check("leader and CGL", l && l.name === "Casey" && d && d.id === "ds1" && d.name === "Sam");
  check("discipling", d.discipling.length === 1 && d.discipling[0].id === "p-kid" && d.discipling[0].addedAt === "2026-09-16" && d.discipling[0].ds === "ds2" && d.discipling[0].pco === "901", d.discipling);
  var pf = data.profiles.ds2;
  check("profile loaded, oldest meeting first", pf && pf.meetings.length === 2 && pf.meetings[0].id === "dm0" && pf.meetings[1].topic === "Identity in Christ"
    && pf.competencies["identity-in-christ"] === "2026-10-20" && pf.notes[0].kind === "prayer" && pf.notes[0].body === "exams" && pf.notes[0].date === "2026-10-20", pf);
  check("only discipling rows have profiles", Object.keys(data.profiles).length === 1, Object.keys(data.profiles));
  check("report meetings come with the profile", pf.reported.length === 1 && pf.reported[0].week === "2026-09-13" && pf.reported[0].topic === "coffee" && pf.reported[0].competency === "", pf.reported);
  check("nothing past yet", data.past.length === 0, data.past);
  check("no CGL extras unless asked", data.otherGroups.length === 0 && data.peers.length === 0);
  // As a CGL: a group filed on another team, and a co-leader's disciple there.
  T.teams.push({ id: "t9", season_id: "s1", slug: "elsewhere", name: "Elsewhere", color_key: "teal", pairings: [], position: 1 });
  T.core_groups.push({ id: "g9", team_id: "t9", external_id: "199", name: "Filed elsewhere", meets_when: "", leader_keys: [] });
  T.people.push({ id: "p-co", full_name: "Co Leader" }, { id: "p-cokid", full_name: "Co Student" });
  T.discipleships.push({ id: "ds9", team_id: "t9", kind: "core", leader_id: "p-co", disciple_id: "p-cokid", position: 0 });
  var teamsBefore = T.teams; T.teams = T.teams.filter(function (x) { return x.id !== "t9"; }); // the CGL can't read that team
  var asCgl = await DB.load({ cgl: true });
  T.teams = teamsBefore;
  check("CGL load: group filed elsewhere", asCgl.otherGroups.length === 1 && asCgl.otherGroups[0].id === "199", asCgl.otherGroups);
  check("CGL load: co-leader's profile elsewhere", asCgl.peers.length === 1 && asCgl.peers[0].ds === "ds9" && asCgl.peers[0].cglName === "Co Leader" && asCgl.peers[0].name === "Co Student" && !!asCgl.profiles.ds9, asCgl.peers);
  T.teams = T.teams.filter(function (x) { return x.id !== "t9"; });
  T.core_groups = T.core_groups.filter(function (x) { return x.id !== "g9"; });
  T.discipleships = T.discipleships.filter(function (x) { return x.id !== "ds9"; });
  data = await DB.load(); t = data.teams["casey-drew"]; l = t.leaders["p-lead"]; d = l.disciples[0]; r = d.reports[0]; g = t.coreGroups[0];
  check("meeting", d.meetings[0].id === "m1" && d.meetings[0].rw === "2026-09-06");
  check("competency", d.competencies["Identity in Christ"] === "2026-09-16");
  var r = d.reports[0];
  check("report totals", r.w === "2026-09-06" && r.met === true && r.ct === "c" && r.jesus === 5 && r.rate === 7 && r.fg === 2 && r.hm === 1 && r.h === 1 && !("rna" in r) && !("wfm" in r), r);
  check("report private", r.note === "a private note" && r.why === "busy week" && !("tk" in r), r);
  check("checkin", d.checkins[0].p === "p-kid" && d.checkins[0].w === "2026-09-13" && d.checkins[0].n === "coffee" && d.checkins[0].t === "", d.checkins);
  var g = t.coreGroups[0];
  check("core group", g.id === "100" && g.people.length === 2 && g.events[0].present[0] === "900" && g.events[0].absent[0] === "901" && g.events[0].visitors === 1, g);
  check("visitors", t.visitors[0].g === "Sam" && t.visitors[0].v === 3 && t.visitors[0].m === 1, t.visitors);

  // A save with nothing changed writes nothing.
  writes = [];
  await DB.saveLeader(t, "p-lead");
  await DB.saveTeam(t);
  check("no-op save writes nothing", writes.length === 0, writes);

  // Edits the UI makes.
  r.rate = 9; delete r.why;                                              // re-rate, clear "why"
  d.reports.push({ w: "2026-09-13", met: false, jesus: 3, rna: true, wfm: [{ c: "card-9", n: "Jordan Example" }], note: "sick" }); // new week
  d.meetings = [{ id: crypto.randomUUID(), date: "2026-09-23", topic: "Scriptures" }];
  delete d.competencies["Identity in Christ"];
  d.competencies["Scriptures"] = "2026-09-23";
  d.discipling.push({ id: crypto.randomUUID(), name: "Nina Ross", addedAt: "2026-10-05" });
  d.fightingFor.push({ id: crypto.randomUUID(), name: "Dani Ellis", addedAt: "2026-10-21" });
  d.checkins[0].n = "";                                                  // clear check-in note
  d.checkins.push({ p: "p-kid", w: "2026-09-20", t: "c", x: "Scriptures", n: "" });
  d.name = "Sam R.";
  writes = [];
  await DB.saveLeader(t, "p-lead");
  check("only CGL rows written", writes.every(function (w) { return !/^(teams|core_group|visitors)/.test(w); }), writes);

  check("rating updated", T.reports.filter(function (x) { return x.id === "r1"; })[0].rating === 9);
  check("why cleared, note kept", T.report_private.filter(function (x) { return x.report_id === "r1"; })[0].rating_why === null
    && T.report_private.filter(function (x) { return x.report_id === "r1"; })[0].note === "a private note");
  var r2 = T.reports.filter(function (x) { return x.week_of === "2026-09-13"; })[0];
  check("new report with null rating", r2 && r2.met === false && r2.rating === null && r2.rating_missed === true && r2.workflow_moves.length === 1 && r2.workflow_moves[0].c === "card-9" && r2.jesus_count === 3, r2);
  check("new report note private", T.report_private.some(function (x) { return x.report_id === r2.id && x.note === "sick"; }));
  check("old meeting deleted, new one added", T.meetings.length === 1 && T.meetings[0].topic === "Scriptures", T.meetings);
  check("competencies swapped", T.competency_completions.length === 1 && T.competency_completions[0].competency === "Scriptures");
  check("discipling + fighting_for rows", T.discipleships.filter(function (x) { return x.kind === "core"; }).length === 2
    && T.discipleships.filter(function (x) { return x.kind === "fighting_for"; }).length === 1);
  check("new people created", T.people.some(function (p) { return p.full_name === "Nina Ross"; }) && T.people.some(function (p) { return p.full_name === "Dani Ellis"; }));
  check("check-in note removed", T.checkin_notes.length === 0, T.checkin_notes);
  check("second check-in", T.checkins.length === 2 && T.checkins.some(function (c) { return c.week_of === "2026-09-20" && c.topic_type === "c"; }));
  check("rename", T.people.filter(function (p) { return p.id === "p-cgl"; })[0].full_name === "Sam R.");
  var naina = d.discipling.filter(function (x) { return x.name === "Nina Ross"; })[0];
  var nainaRow = T.discipleships.filter(function (x) { return x.kind === "core" && x.disciple_id === naina.id; })[0];
  check("a new list name learns its discipleship id", naina.ds && naina.ds === nainaRow.id, naina);

  // The CGL's discipleship profile for the new disciple.
  var m = await DB.addDiscipleMeeting(naina.ds, { date: "2026-10-28", topic: "  Spiritual Habits " });
  check("profile meeting added, trimmed", m.date === "2026-10-28" && m.topic === "Spiritual Habits" && T.disciple_meetings.some(function (x) { return x.id === m.id && x.discipleship_id === naina.ds; }), m);
  var m2 = await DB.updateDiscipleMeeting(m.id, { date: "2026-10-29", topic: "Scriptures" });
  check("profile meeting edited", m2.date === "2026-10-29" && m2.topic === "Scriptures", m2);
  await DB.setDiscipleCompetency(naina.ds, "scriptures", "2026-10-29");
  await DB.setDiscipleCompetency(naina.ds, "scriptures", "2026-10-30");
  check("competency set once, re-dated", T.disciple_competencies.filter(function (x) { return x.discipleship_id === naina.ds; }).length === 1
    && T.disciple_competencies.filter(function (x) { return x.discipleship_id === naina.ds; })[0].completed_on === "2026-10-30");
  await DB.setDiscipleCompetency(naina.ds, "scriptures", null);
  check("competency unchecked", !T.disciple_competencies.some(function (x) { return x.discipleship_id === naina.ds; }));
  var note = await DB.addDiscipleNote(naina.ds, { kind: "praise", date: "2026-10-29", body: " new job " });
  check("profile note added", note.kind === "praise" && note.body === "new job" && note.date === "2026-10-29", note);
  note = await DB.updateDiscipleNote(note.id, { kind: "other", date: "2026-10-30", body: "moving" });
  check("profile note edited", note.kind === "other" && note.date === "2026-10-30" && note.body === "moving", note);
  var reloaded = await DB.loadProfiles([naina.ds]);
  check("profile reloads", reloaded[naina.ds].meetings.length === 1 && reloaded[naina.ds].notes.length === 1, reloaded);
  await DB.deleteDiscipleMeeting(m.id); await DB.deleteDiscipleNote(note.id);
  check("profile meeting and note deleted", !T.disciple_meetings.some(function (x) { return x.discipleship_id === naina.ds; })
    && !T.disciple_notes.some(function (x) { return x.discipleship_id === naina.ds; }));

  // Reload: the database now says exactly what the UI holds.
  var again = (await DB.load()).teams["casey-drew"];
  check("round trip", JSON.stringify(canon(again)) === JSON.stringify(canon(t)),
    { db: canon(again.leaders["p-lead"].disciples[0]), ui: canon(d) });

  // Fixing the spelling of someone on the discipling list.
  var before = T.discipleships.length;
  d.discipling.filter(function (x) { return x.id === "p-kid"; })[0].name = "Ava Martin";
  writes = [];
  await DB.saveLeader(t, "p-lead");
  check("discipling rename updates the person", T.people.filter(function (p) { return p.id === "p-kid"; })[0].full_name === "Ava Martin");
  check("rename adds no rows", T.discipleships.length === before && writes.every(function (w) { return !/:insert|:delete/.test(w); }), writes);

  // Taking someone off the discipling list keeps their row and profile; putting them back restores them.
  var kid = d.discipling.filter(function (x) { return x.id === "p-kid"; })[0];
  d.discipling = d.discipling.filter(function (x) { return x.id !== "p-kid"; });
  await DB.saveLeader(t, "p-lead");
  var kidRow = T.discipleships.filter(function (x) { return x.id === "ds2"; })[0];
  check("taken off the list: row kept and marked", kidRow && /^\d{4}-\d\d-\d\d$/.test(kidRow.removed_on), kidRow);
  check("its profile is kept", T.disciple_meetings.some(function (x) { return x.discipleship_id === "ds2"; }) && T.disciple_notes.some(function (x) { return x.discipleship_id === "ds2"; }));
  var later = await DB.load();
  var ld = later.teams["casey-drew"].leaders["p-lead"].disciples[0];
  check("reload: off the list, listed as past with its profile", !ld.discipling.some(function (x) { return x.id === "p-kid"; })
    && later.past.length === 1 && later.past[0].ds === "ds2" && later.past[0].cgl === "p-cgl" && later.past[0].team === "casey-drew" && later.profiles.ds2.meetings.length === 2, later.past);
  d.discipling.push({ id: "p-kid", name: kid.name, addedAt: kid.addedAt });
  await DB.saveLeader(t, "p-lead");
  check("put back: same row, removal cleared", kidRow.removed_on === null && d.discipling[d.discipling.length - 1].ds === "ds2"
    && T.discipleships.filter(function (x) { return x.disciple_id === "p-kid"; }).length === 1, kidRow);
  d.discipling = d.discipling.filter(function (x) { return x.id !== "p-kid"; });
  d.fightingFor = [];
  await DB.saveLeader(t, "p-lead");
  check("fighting-for rows are deleted outright", !T.discipleships.some(function (x) { return x.kind === "fighting_for"; }));
  check("relation removed, person kept", T.people.some(function (p) { return p.id === "p-kid"; }));
  l.disciples = [];
  await DB.saveLeader(t, "p-lead");
  check("CGL removed with their records", T.discipleships.filter(function (x) { return x.kind === "resource"; }).length === 0
    && T.reports.length === 0 && T.checkins.length === 0);

  // Team meta, visitors and a re-imported core group.
  t.name = "Renamed Team";
  t.visitors = [{ g: "Sam", w: "2026-09-20", v: 5, m: 1 }];
  t.coreGroups[0].events.push({ id: "5001", date: "2026-09-21", present: ["900", "901"], absent: [], visitors: 0 });
  await DB.saveTeam(t);
  check("team renamed", T.teams[0].name === "Renamed Team");
  check("visitors replaced", T.visitors.length === 1 && T.visitors[0].week_of === "2026-09-20" && T.visitors[0].visitor_count === 5, T.visitors);
  check("core group re-imported", T.core_group_events.length === 2 && T.core_group_attendance.length === 4, T.core_group_attendance.length);

  // New team and leader created from the UI.
  var nt = { id: "new-team", name: "New Team", colorKey: "teal", pairings: [], leaders: {} };
  var lid = crypto.randomUUID();
  nt.leaders[lid] = { id: lid, name: "Taylor", disciples: [{ id: crypto.randomUUID(), name: "Jamie", discipling: [], fightingFor: [], meetings: [], competencies: {}, checkins: [], reports: [] }] };
  await DB.saveTeam(nt);
  await DB.createLeader(nt, lid);
  var ntRow = T.teams.filter(function (x) { return x.slug === "new-team"; })[0];
  check("new team row", ntRow && ntRow.season_id === "s1" && ntRow.color_key === "teal");
  check("new leader + CGL", T.team_leads.some(function (x) { return x.team_id === ntRow.id && x.person_id === lid; })
    && T.discipleships.some(function (x) { return x.team_id === ntRow.id && x.kind === "resource" && x.leader_id === lid; }));

  await DB.removeTeam("new-team");
  check("team removed with children", !T.teams.some(function (x) { return x.slug === "new-team"; }) && !T.team_leads.some(function (x) { return x.person_id === lid; }));

  // Spiritual milestones.
  var saved = await DB.addMilestone({ date: "2026-10-25", name: "  Test Person ", kind: "salvation", event: " Sunday Reset ", notes: "  " });
  check("milestone saved, trimmed, empty notes dropped", T.milestones.length === 1 && T.milestones[0].person_name === "Test Person"
    && T.milestones[0].event === "Sunday Reset" && T.milestones[0].notes === null && saved.name === "Test Person" && saved.kind === "salvation", T.milestones);
  var loaded = await DB.loadMilestones();
  check("milestones load", loaded.length === 1 && loaded[0].date === "2026-10-25" && loaded[0].notes === "", loaded);
  await DB.deleteMilestone(saved.id);
  check("milestone deleted", T.milestones.length === 0);
  var linked = await DB.addMilestone({ date: "2026-10-26", name: "Alex Rivera", kind: "water_baptism", event: "Baptism Night", pcoId: "100000001", pcoName: "Alex Rivera" });
  check("linked milestone keeps its Planning Center person", T.milestones[0].pco_person_id === "100000001" && T.milestones[0].pco_person_name === "Alex Rivera"
    && linked.pcoId === "100000001" && linked.pcoSynced === false && linked.pcoError === "", T.milestones[0]);
  await DB.deleteMilestone(linked.id);
  // Editing milestones: what Planning Center needs afterwards.
  var sv = await DB.addMilestone({ date: "2026-09-10", name: "Eva", kind: "salvation", event: "Reset", pcoId: "500", pcoName: "Eva Smith" });
  Object.assign(T.milestones.filter(function (x) { return x.id === sv.id; })[0], { pco_synced_at: "2026-10-28T00:00:00Z", pco_note_id: "n1" });
  var prev = (await DB.loadMilestones()).filter(function (x) { return x.id === sv.id; })[0];
  var ed = await DB.updateMilestone(sv.id, { date: "2026-09-11", name: "Eva", kind: "salvation", event: "Reset", notes: "more", pcoId: "500", pcoName: "Eva Smith" }, prev);
  var row = T.milestones.filter(function (x) { return x.id === sv.id; })[0];
  check("salvation detail edit: resend, keep the note to rewrite", row.occurred_on === "2026-09-11" && row.pco_synced_at === null && row.pco_note_id === "n1" && ed.pcoSynced === false, row);
  row.pco_synced_at = "2026-10-28T00:00:00Z"; row.pco_field_set = true;
  prev = (await DB.loadMilestones()).filter(function (x) { return x.id === sv.id; })[0];
  await DB.updateMilestone(sv.id, { date: "2026-09-11", name: "Eva", kind: "salvation", event: "Reset", notes: "more", pcoId: "600", pcoName: "Eva Jones" }, prev);
  check("person changed: resend with a new note", row.pco_person_id === "600" && row.pco_synced_at === null && row.pco_note_id === null && row.pco_field_set === false, row);
  var bp = await DB.addMilestone({ date: "2026-10-10", name: "Sam", kind: "water_baptism", event: "Lake", pcoId: "700", pcoName: "Sam Just" });
  var brow = T.milestones.filter(function (x) { return x.id === bp.id; })[0];
  brow.pco_synced_at = "2026-10-28T00:00:00Z";
  prev = (await DB.loadMilestones()).filter(function (x) { return x.id === bp.id; })[0];
  await DB.updateMilestone(bp.id, { date: "2026-10-11", name: "Sam", kind: "water_baptism", event: "Lake Night", notes: "x", pcoId: "700", pcoName: "Sam Just" }, prev);
  check("baptism detail edit: Planning Center already right", brow.event === "Lake Night" && brow.pco_synced_at === "2026-10-28T00:00:00Z", brow);
  await DB.deleteMilestone(sv.id); await DB.deleteMilestone(bp.id);

  var plain = await DB.addMilestone({ date: "2026-10-26", name: "Someone", kind: "healing", event: "Core Group", pcoName: "ignored" });
  check("unlinked milestone stores no Planning Center fields", T.milestones[0].pco_person_id === null && T.milestones[0].pco_person_name === null && plain.pcoId === "");
  await DB.deleteMilestone(plain.id);

  print((failed ? "FAILED " : "PASSED ") + passed + " passed, " + failed + " failed");
})().catch(function (e) { print("ERROR " + e + "\n" + e.stack); });
