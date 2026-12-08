// Planning Center → Trellis sync for Core Groups.
//
// For every active group in the Core Groups group type, for the current season:
//   core_groups / core_group_members   the group and its current leaders and members
//   core_group_events / attendance     past events where attendance was taken
//   visitors                           one row per group per week: met (not canceled) and visitors
// and, from People, the open cards in the workflows named in settings (pco.workflows):
//   workflow_cards                     who each card is for, its step, and when someone last acted on it
//   people.pco_person_id               filled in for CGLs from the Core Group leader rosters
//   people.email                       each CGL's primary email in Planning Center, so they can sign in
//   leader_events / attendance         leader meetings this season, for each CGL's attendance: events
//                                      named in pco.resourceEvents in the groups of pco.resourceGroupType,
//                                      and events named in pco.leaderEvents in the group pco.leaderGroup
//   pco_new_profiles                   every Planning Center profile created since the school year's
//                                      seasons.new_profiles_since, for the front
//                                      page's conversion and retention rates
//   people.pco_person_id (Core Members) a name on a CGL's discipling list that matches exactly one
//                                      person on the roster of a Core Group that CGL leads, or else
//                                      exactly one profile in the whole Planning Center directory
// A group already in Trellis keeps its team; a new group is placed on the team whose pairings
// name one of its leaders, and is reported as unmatched otherwise.
//
// Callers: the pg_cron job (x-sync-token header, checked against Vault) or a signed-in admin.
// Body: { "dryRun": true } reports what would change without writing.
// Secrets: PCO_APP_ID (or PCO_CLIENT_ID), PCO_SECRET (Planning Center personal access token).
// Which groups, events and workflows to read, and the time zone, come from the ministry settings
// (public.ministry_settings, edited on Trellis's Settings page; defaults below match web/ministry.js).
// Optional overrides by Planning Center id: PCO_CORE_GROUP_TYPE_ID, PCO_RESOURCE_GROUP_TYPE_ID, PCO_CGL_GROUP_ID.
import { createClient } from "jsr:@supabase/supabase-js@2";

const PCO = "https://api.planningcenteronline.com/groups/v2";
const PEOPLE = "https://api.planningcenteronline.com/people/v2";
// Defaults; each run overlays the saved ministry settings (loadSettings).
const DEFAULTS = {
  timezone: "America/New_York",
  pco: {
    coreGroupType: "Core Groups", resourceGroupType: "Resource Teams", resourceEvents: ["Resource Team Meeting"],
    leaderGroup: "Core Group Leaders", leaderEvents: ["Leaders Meeting"], workflows: ["New Contact", "Inactive Members"],
  },
};
let SETTINGS = DEFAULTS;
let TIME_ZONE = DEFAULTS.timezone;

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});
const PCO_ID = Deno.env.get("PCO_APP_ID") ?? Deno.env.get("PCO_CLIENT_ID") ?? "";
const pcoAuth = "Basic " + btoa(`${PCO_ID}:${Deno.env.get("PCO_SECRET") ?? ""}`);

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// ---------- Planning Center ----------

type Resource = { id: string; type: string; attributes: Record<string, any>; relationships?: Record<string, any> };

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
let pcoCalls = 0;

async function pcoFetch(url: string): Promise<any> {
  for (let attempt = 0; attempt < 6; attempt++) {
    pcoCalls++;
    const r = await fetch(url, { headers: { Authorization: pcoAuth } });
    if (r.status === 429) { // 100 requests per 20 seconds
      await sleep((Number(r.headers.get("Retry-After")) || 2) * 1000 + 250);
      continue;
    }
    if (r.status === 401) {
      throw new Error(PCO_ID && Deno.env.get("PCO_SECRET")
        ? "Planning Center rejected the token: check the Application ID and Secret, and that it is a Personal Access Token"
        : "Missing secrets: set PCO_APP_ID and PCO_SECRET in Edge Function secrets");
    }
    if (!r.ok) throw new Error(`Planning Center returned ${r.status} for ${new URL(url).pathname}`);
    return await r.json();
  }
  throw new Error("Planning Center kept rate-limiting the sync");
}

// Every page of a list endpoint.
async function pcoAll(path: string): Promise<{ data: Resource[]; included: Resource[] }> {
  const data: Resource[] = [], included: Resource[] = [];
  let url: string | null = path.startsWith("http") ? path : PCO + path;
  while (url) {
    const page = await pcoFetch(url);
    data.push(...page.data);
    if (page.included) included.push(...page.included);
    url = page.links?.next ?? null;
  }
  return { data, included };
}

// ---------- settings ----------

async function loadSettings() {
  const row = (await must(db.from("ministry_settings").select("settings").eq("id", 1)))[0];
  const saved = (row && row.settings) || {};
  SETTINGS = { timezone: saved.timezone || DEFAULTS.timezone, pco: { ...DEFAULTS.pco, ...(saved.pco || {}) } };
  TIME_ZONE = SETTINGS.timezone;
}
const same = (a: string, b: string) => String(a || "").trim().toLowerCase() === String(b || "").trim().toLowerCase();
// A group type's id, by the name in settings (or the env override). Null when the setting is blank.
async function groupTypeId(name: string, envKey: string): Promise<string | null> {
  const env = Deno.env.get(envKey);
  if (env) return env;
  if (!String(name || "").trim()) return null;
  const types = (await pcoAll(`/group_types?per_page=100`)).data;
  const t = types.find((x) => same(x.attributes.name, name));
  if (!t) throw new Error(`Planning Center has no group type named "${name}" (Settings → Planning Center)`);
  return t.id;
}
async function groupByName(name: string, envKey: string): Promise<Resource | null> {
  const env = Deno.env.get(envKey);
  if (env) return (await pcoFetch(`${PCO}/groups/${env}`)).data;
  if (!String(name || "").trim()) return null;
  const found = (await pcoAll(`/groups?where[name]=${encodeURIComponent(name)}&per_page=100`)).data;
  const g = found.find((x) => same(x.attributes.name, name)) ?? found[0];
  if (!g) throw new Error(`Planning Center has no group named "${name}" (Settings → Planning Center)`);
  return g;
}
const eventMatcher = (names: string[]) => {
  const want = (names || []).map((n) => String(n).trim().toLowerCase()).filter(Boolean);
  return (eventName: string) => want.some((w) => String(eventName || "").toLowerCase().includes(w));
};

// ---------- helpers ----------

function localDate(iso: string): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: TIME_ZONE, year: "numeric", month: "2-digit", day: "2-digit" })
    .format(new Date(iso));
}
function sundayOf(day: string): string {
  const d = new Date(day + "T12:00:00Z");
  d.setUTCDate(d.getUTCDate() - d.getUTCDay());
  return d.toISOString().slice(0, 10);
}
// "Core Group: Alex, Jordan, & Casey" -> "Alex, Jordan & Casey"
function groupLabel(name: string): string {
  return name.replace(/^core group:\s*/i, "").replace(/\s+core group$/i, "").replace(/,\s*&/g, " &")
    .replace(/[‘’]/g, "'").trim();
}
// "Meets weekly on Mondays from 7:30-9pm" -> "Mondays, 7:30–9 pm"
function meetsWhen(schedule: string | null): string | null {
  if (!schedule) return null;
  const m = schedule.match(/on (\w+) from (.+)$/i);
  if (!m) return schedule;
  return `${m[1]}, ${m[2].replace(/-/g, "–").replace(/(\d)\s*(am|pm)\b/gi, "$1 $2").toLowerCase()}`;
}
// Every word of a name, lowercased without apostrophes: "De’Andre Wood" -> deandre, wood
function nameWords(n: string): string[] {
  return String(n || "").toLowerCase().replace(/\(.*?\)/g, " ").replace(/[’']/g, "").split(/[^a-z]+/).filter(Boolean);
}

// ---------- sync ----------

async function sync(dryRun: boolean) {
  await loadSettings();
  const season = (await must(db.from("seasons").select("id, name, starts_on, new_profiles_since").eq("is_current", true)))[0];
  if (!season) throw new Error("No current school year in Trellis");
  const teams = await must(db.from("teams").select("id, slug, name, pairings").eq("season_id", season.id));
  const teamIds = teams.map((t: any) => t.id);
  const existing = await must(db.from("core_groups").select("id, team_id, external_id, leader_keys").in("team_id", teamIds));
  const byExternal = new Map(existing.map((g: any) => [g.external_id, g]));
  // Visitor counts stay on the team that already has them (a group can be on one team for
  // attendance and on a staff-led team for visitors).
  const visitorTeam = new Map((await must(db.from("visitors").select("group_label, team_id").in("team_id", teamIds)))
    .map((v: any) => [v.group_label, v.team_id]));

  // Team lookup for groups Trellis has not seen: names in each team's pairings. Pairings hold full
  // names ("Alex Rivera") or older first names ("Rivera"); a full-name match wins over a single word.
  const pairingKeys = teams.map((t: any) => ({
    team: t,
    names: new Set<string>((t.pairings || []).flat().map(plainName)),
    keys: new Set<string>((t.pairings || []).flat().flatMap(nameWords)),
  }));

  const coreType = await groupTypeId(SETTINGS.pco.coreGroupType, "PCO_CORE_GROUP_TYPE_ID");
  if (!coreType) throw new Error("No Core Group group type in Settings → Planning Center");
  const groups = (await pcoAll(`/group_types/${coreType}/groups?per_page=100`)).data
    .filter((g) => !g.attributes.archived_at);
  // Tag names by id, with the tag group each belongs to (e.g. "Guys" / "Girls" for gender).
  // Tags only sort the front page, so a failure here is noted in the summary and the sync goes on.
  const tagInfo = new Map<string, { group: string; name: string }>();
  let tagsOk = true;
  try {
    const tg = await pcoAll(`/tag_groups?include=tags&per_page=100`);
    const groupOfTag = new Map<string, string>();
    for (const grp of tg.data) {
      for (const t of grp.relationships?.tags?.data ?? []) groupOfTag.set(t.id, grp.attributes.name ?? "");
    }
    for (const t of tg.included.filter((r) => r.type === "Tag")) {
      tagInfo.set(t.id, { group: groupOfTag.get(t.id) ?? "", name: t.attributes.name ?? "" });
    }
  } catch (e) {
    tagsOk = false;
    console.error("Couldn't read Planning Center tag groups", e);
  }
  const now = Date.now();
  const summary = {
    season: season.name, groups: 0, new_groups: [] as string[], unmatched: [] as string[],
    members: 0, events: 0, attendance: 0, visitor_weeks: 0, visitors: 0, removed_events: 0,
    tags_error: tagsOk ? null as string | null : "Couldn't read Planning Center tag groups",
  };

  for (const g of groups) {
    const label = groupLabel(g.attributes.name);
    const memberships = await pcoAll(`/groups/${g.id}/memberships?include=person&per_page=100`);
    const people = new Map(memberships.included.filter((r) => r.type === "Person").map((p) => [p.id,
      `${p.attributes.first_name ?? ""} ${p.attributes.last_name ?? ""}`.trim()]));
    const members = memberships.data.map((m) => ({
      external_id: m.relationships!.person.data.id as string,
      name: people.get(m.relationships!.person.data.id) || "Unknown",
      role: m.attributes.role === "leader" ? "leader" : "member",
    }));
    const leaderNames = members.filter((m) => m.role === "leader").map((m) => m.name);
    // The group's own tags carry their names, so they're read even if the tag groups weren't.
    let tags: { group: string; name: string }[] | null = null;
    try {
      tags = (await pcoAll(`/groups/${g.id}/tags?per_page=100`)).data
        .map((t) => tagInfo.get(t.id) ?? { group: "", name: t.attributes.name ?? "" })
        .filter((t) => t.name);
    } catch (e) {
      summary.tags_error = `Couldn't read tags for ${label}`;
      console.error(summary.tags_error, e);
    }

    // Which team?
    let row: any = byExternal.get(g.id);
    let teamId: string | undefined = row?.team_id;
    let leaderKeys: string[] = row?.leader_keys ?? [];
    if (!teamId) {
      const keys = leaderNames.flatMap(nameWords);
      let hits = pairingKeys.filter((p) => leaderNames.some((n) => p.names.has(plainName(n))));
      if (!hits.length) hits = pairingKeys.filter((p) => keys.some((k) => p.keys.has(k)));
      if (hits.length !== 1) { summary.unmatched.push(label); continue; }
      teamId = hits[0].team.id;
      leaderKeys = keys.filter((k) => hits[0].keys.has(k));
      summary.new_groups.push(label);
    }
    summary.groups++;

    // Past events this season.
    const events = (await pcoAll(`/groups/${g.id}/events?order=starts_at&per_page=100`)).data
      .filter((e) => localDate(e.attributes.starts_at) >= season.starts_on && Date.parse(e.attributes.starts_at) <= now);

    const weeks = new Map<string, { met: boolean; visitors: number }>();
    const taken: { external_id: string; held_on: string; visitor_count: number; attendance: Resource[] }[] = [];
    for (const e of events) {
      const day = localDate(e.attributes.starts_at);
      const week = sundayOf(day);
      const w = weeks.get(week) ?? { met: false, visitors: 0 };
      if (!e.attributes.canceled) {
        w.met = true;
        w.visitors += e.attributes.visitors_count ?? 0;
        const attendance = (await pcoAll(`/events/${e.id}/attendances?per_page=100`)).data;
        if (attendance.length) taken.push({ external_id: e.id, held_on: day, visitor_count: e.attributes.visitors_count ?? 0, attendance });
      }
      weeks.set(week, w);
    }
    summary.members += members.length;
    summary.events += taken.length;
    summary.visitor_weeks += weeks.size;
    summary.visitors += [...weeks.values()].reduce((s, w) => s + w.visitors, 0);
    summary.attendance += taken.reduce((s, e) => s + e.attendance.length, 0);
    if (dryRun) continue;

    // ---- write ----
    const gid = (await must(db.from("core_groups").upsert({
      team_id: teamId, external_id: g.id, name: label, meets_when: meetsWhen(g.attributes.schedule), leader_keys: leaderKeys,
      ...(tags ? { tags } : {}),
    }, { onConflict: "team_id,external_id" }).select("id")))[0].id;

    const memRows = members.length
      ? await must(db.from("core_group_members").upsert(members.map((m) => ({ core_group_id: gid, ...m })),
        { onConflict: "core_group_id,external_id" }).select("id, external_id"))
      : [];
    const memberId = new Map(memRows.map((m: any) => [m.external_id, m.id]));
    await must(db.from("core_group_members").delete().eq("core_group_id", gid)
      .not("external_id", "in", `(${[...memberId.keys(), "0"].join(",")})`));

    const evRows = taken.length
      ? await must(db.from("core_group_events").upsert(taken.map((e) => ({
        core_group_id: gid, external_id: e.external_id, held_on: e.held_on, visitor_count: e.visitor_count,
      })), { onConflict: "core_group_id,external_id" }).select("id, external_id"))
      : [];
    const eventId = new Map(evRows.map((e: any) => [e.external_id, e.id]));
    const stale = await must(db.from("core_group_events").delete().eq("core_group_id", gid)
      .not("external_id", "in", `(${[...eventId.keys(), "0"].join(",")})`).select("id"));
    summary.removed_events += stale.length;

    if (eventId.size) {
      await must(db.from("core_group_attendance").delete().in("event_id", [...eventId.values()]));
      const att = taken.flatMap((e) => e.attendance
        .filter((a) => memberId.has(a.relationships!.person.data.id))
        .map((a) => ({
          event_id: eventId.get(e.external_id), member_id: memberId.get(a.relationships!.person.data.id),
          present: !!a.attributes.attended,
        })));
      for (let i = 0; i < att.length; i += 500) await must(db.from("core_group_attendance").insert(att.slice(i, i + 500)));
    }

    if (weeks.size) {
      await must(db.from("visitors").upsert([...weeks.entries()].map(([week_of, w]) => ({
        team_id: visitorTeam.get(label) ?? teamId, group_label: label, week_of, met: w.met, visitor_count: w.visitors,
      })), { onConflict: "team_id,group_label,week_of" }));
    }
  }
  const workflows = await syncWorkflows(dryRun);
  const sign_in = await syncCglEmails(dryRun, teamIds);
  const core_members_linked = await linkCoreMembers(dryRun, teamIds);
  let leader_meetings: unknown;
  try { leader_meetings = await syncLeaderEvents(dryRun, season.starts_on); }
  catch (e) { leader_meetings = { error: e instanceof Error ? e.message : String(e) }; console.error("leader meetings", e); }
  let new_profiles: unknown = null;
  if (season.new_profiles_since) {
    try { new_profiles = await syncNewProfiles(dryRun, season.new_profiles_since); }
    catch (e) { new_profiles = { error: e instanceof Error ? e.message : String(e) }; console.error("new profiles", e); }
  }
  return { ...summary, workflows, sign_in, core_members_linked, leader_meetings, new_profiles, planning_center_requests: pcoCalls };
}

// ---------- new profiles ----------

// Every Planning Center profile created on or after `since` (a local date), for conversion and retention.
async function syncNewProfiles(dryRun: boolean, since: string) {
  // Local midnight that day, e.g. "GMT-04:00" in summer, "GMT-05:00" in winter in the Eastern time zone.
  const offset = new Intl.DateTimeFormat("en-US", { timeZone: TIME_ZONE, timeZoneName: "longOffset" })
    .formatToParts(new Date(since + "T12:00:00Z")).find((x) => x.type === "timeZoneName")?.value.replace("GMT", "") || "-05:00";
  const from = `${since}T00:00:00${offset}`;
  const people = (await pcoAll(`${PEOPLE}/people?where[created_at][gte]=${encodeURIComponent(from)}&order=created_at&per_page=100`)).data
    .filter((p) => Date.parse(p.attributes.created_at) >= Date.parse(from));
  const rows = people.map((p) => ({
    pco_person_id: p.id,
    name: (p.attributes.name || `${p.attributes.first_name ?? ""} ${p.attributes.last_name ?? ""}`).trim() || "Unknown",
    created_at: p.attributes.created_at,
    synced_at: new Date().toISOString(),
  }));
  const out = { since, profiles: rows.length, removed: 0 };
  if (dryRun) return out;
  for (let i = 0; i < rows.length; i += 500) await must(db.from("pco_new_profiles").upsert(rows.slice(i, i + 500), { onConflict: "pco_person_id" }));
  const stale = await must(db.from("pco_new_profiles").delete()
    .not("pco_person_id", "in", `(${[...rows.map((r) => r.pco_person_id), "0"].join(",")})`).select("pco_person_id"));
  out.removed = stale.length;
  return out;
}

// ---------- Sunday leader meetings ----------

// Resource Team meetings (pco.resourceEvents in the pco.resourceGroupType groups) and all-leader
// meetings (pco.leaderEvents in the pco.leaderGroup group), this season, past and not canceled, with attendance.
async function syncLeaderEvents(dryRun: boolean, seasonStart: string) {
  const now = Date.now();
  const sources: { group: Resource; kind: "resource" | "reset"; match: (n: string) => boolean }[] = [];
  const resourceType = await groupTypeId(SETTINGS.pco.resourceGroupType, "PCO_RESOURCE_GROUP_TYPE_ID");
  if (resourceType && (SETTINGS.pco.resourceEvents || []).length) {
    const resourceGroups = (await pcoAll(`/group_types/${resourceType}/groups?per_page=100`)).data
      .filter((g) => !g.attributes.archived_at);
    for (const g of resourceGroups) sources.push({ group: g, kind: "resource", match: eventMatcher(SETTINGS.pco.resourceEvents) });
  }
  const leaders = (SETTINGS.pco.leaderEvents || []).length ? await groupByName(SETTINGS.pco.leaderGroup, "PCO_CGL_GROUP_ID") : null;
  if (leaders) sources.push({ group: leaders, kind: "reset", match: eventMatcher(SETTINGS.pco.leaderEvents) });

  const rows: any[] = [], att: any[] = [];
  for (const src of sources) {
    const events = (await pcoAll(`/groups/${src.group.id}/events?order=starts_at&per_page=100`)).data.filter((e) => {
      const day = localDate(e.attributes.starts_at);
      return day >= seasonStart && Date.parse(e.attributes.starts_at) <= now && !e.attributes.canceled &&
        src.match(e.attributes.name || "");
    });
    for (const e of events) {
      const attendance = (await pcoAll(`/events/${e.id}/attendances?per_page=100`)).data;
      if (!attendance.length) continue; // attendance not taken
      rows.push({
        external_id: e.id, group_external_id: src.group.id, group_name: src.group.attributes.name, kind: src.kind,
        name: e.attributes.name, held_on: localDate(e.attributes.starts_at),
      });
      for (const a of attendance) {
        const pid = a.relationships?.person?.data?.id;
        if (pid) att.push({ event_id: e.id, pco_person_id: pid, present: !!a.attributes.attended });
      }
    }
  }
  const result = {
    resource: rows.filter((r) => r.kind === "resource").length, reset: rows.filter((r) => r.kind === "reset").length,
    attendance: att.length, removed: 0,
  };
  if (dryRun) return result;
  if (rows.length) await must(db.from("leader_events").upsert(rows, { onConflict: "external_id" }));
  const stale = await must(db.from("leader_events").delete()
    .not("external_id", "in", `(${[...rows.map((r) => r.external_id), "0"].join(",")})`).select("external_id"));
  result.removed = stale.length;
  if (rows.length) {
    await must(db.from("leader_attendance").delete().in("event_id", rows.map((r) => r.external_id)));
    for (let i = 0; i < att.length; i += 500) await must(db.from("leader_attendance").insert(att.slice(i, i + 500)));
  }
  return result;
}

// ---------- People workflows ----------

const plainName = (n: string) => n.toLowerCase().replace(/[‘’']/g, "").replace(/\s+/g, " ").trim();

// When someone last did something on a card: its latest note, step move, skip, assignment, form...
// Planning Center's reminder emails ("notify") and automations also touch a card, so they don't count.
async function lastChange(personId: string, cardId: string, moved: string | null, types: Record<string, number>) {
  let latest = moved;
  const acts = (await pcoAll(`${PEOPLE}/people/${personId}/workflow_cards/${cardId}/activities?per_page=100`)).data;
  for (const a of acts) {
    const t = String(a.attributes.type ?? "unknown");
    types[t] = (types[t] ?? 0) + 1;
    if (/^(notify|automation)$/.test(t)) continue;
    const at = a.attributes.created_at;
    if (at && (!latest || at > latest)) latest = at;
  }
  return latest;
}

async function syncWorkflows(dryRun: boolean) {
  const out = { cards: 0, cards_checked: 0, linked: [] as string[], unlinked_assignees: [] as string[], activity_types: {} as Record<string, number> };
  const flows = (await pcoAll(`${PEOPLE}/workflows?include=steps&per_page=100`));
  const steps = new Map(flows.included.filter((r) => r.type === "WorkflowStep").map((st) => [st.id, st]));
  const prev = new Map((await must(db.from("workflow_cards").select("id, card_updated_at, last_change_at")))
    .map((c: any) => [c.id, c]));

  const rows: any[] = [];
  const assignees = new Map<string, string>();
  for (const wf of flows.data) {
    const kind = (SETTINGS.pco.workflows || []).find((n) => same(n, wf.attributes.name));
    if (!kind || wf.attributes.archived_at) continue;
    const order = (wf.relationships!.steps.data as any[]).map((r) => steps.get(r.id)).filter(Boolean)
      .sort((a: any, b: any) => a.attributes.sequence - b.attributes.sequence);
    for (const stage of ["ready", "snoozed"]) {
      const cards = await pcoAll(`${PEOPLE}/workflows/${wf.id}/cards?where[stage]=${stage}&include=assignee,person&per_page=100`);
      const names = new Map(cards.included.filter((r) => r.type === "Person").map((p) => [p.id, p.attributes.name as string]));
      for (const c of cards.data) {
        const assignee = c.relationships?.assignee?.data?.id;
        const person = c.relationships?.person?.data?.id;
        const stepId = c.relationships?.current_step?.data?.id ?? c.links?.html?.match(/steps\/(\d+)/)?.[1];
        if (!assignee || !person || c.attributes.stage !== stage) continue;
        assignees.set(assignee, names.get(assignee) ?? "");
        const idx = order.findIndex((st: any) => st.id === stepId);
        const was: any = prev.get(c.id);
        let last = was?.last_change_at ?? null;
        if (!was || !last || Date.parse(was.card_updated_at) !== Date.parse(c.attributes.updated_at)) {
          last = await lastChange(person, c.id, c.attributes.moved_to_step_at, out.activity_types);
          out.cards_checked++;
        }
        rows.push({
          id: c.id, workflow: kind, assignee_pco_id: assignee, person_pco_id: person,
          person_name: names.get(person) || "Unknown",
          step_name: idx >= 0 ? (order[idx] as any).attributes.name : null,
          step_number: idx >= 0 ? idx + 1 : null, step_count: order.length,
          stage, moved_at: c.attributes.moved_to_step_at, card_updated_at: c.attributes.updated_at,
          last_change_at: last, synced_at: new Date().toISOString(),
        });
      }
    }
  }
  out.cards = rows.length;

  // Link CGLs to Planning Center: a unique name match among Core Group leaders and card assignees.
  const cgls = await must(db.from("people").select("id, full_name, discipleships!discipleships_disciple_id_fkey!inner(kind)")
    .is("pco_person_id", null).eq("discipleships.kind", "resource"));
  const leaders = await must(db.from("core_group_members").select("external_id, name").eq("role", "leader"));
  const byName = new Map<string, Set<string>>();
  const add = (name: string, id: string) => { const k = plainName(name); if (!byName.has(k)) byName.set(k, new Set()); byName.get(k)!.add(id); };
  leaders.forEach((l: any) => add(l.name, l.external_id));
  assignees.forEach((name, id) => name && add(name, id));
  const taken = new Set((await must(db.from("people").select("pco_person_id").not("pco_person_id", "is", null)))
    .map((p: any) => p.pco_person_id));
  for (const p of cgls) {
    const ids = byName.get(plainName(p.full_name));
    if (!ids || ids.size !== 1) continue;
    const id = [...ids][0];
    if (taken.has(id)) continue;
    taken.add(id);
    out.linked.push(p.full_name);
    if (!dryRun) await must(db.from("people").update({ pco_person_id: id }).eq("id", p.id));
  }
  const linkedIds = dryRun ? taken : new Set((await must(db.from("people").select("pco_person_id").not("pco_person_id", "is", null)))
    .map((p: any) => p.pco_person_id));
  assignees.forEach((name, id) => { if (!linkedIds.has(id)) out.unlinked_assignees.push(name || id); });

  if (dryRun) return out;
  for (let i = 0; i < rows.length; i += 500) await must(db.from("workflow_cards").upsert(rows.slice(i, i + 500)));
  await must(db.from("workflow_cards").delete().not("id", "in", `(${[...rows.map((r) => r.id), "0"].join(",")})`));
  return out;
}

// ---------- Core Members ----------

// Names compared for linking: case, apostrophes, spacing and accents don't matter ("Nieves Álvarez"
// matches "Nieves Alvarez").
const linkKey = (n: string) => plainName(n.normalize("NFD").replace(/[\u0300-\u036f]/g, ""));

// Link people on CGLs' discipling lists to Planning Center, when no one in Trellis has that profile yet:
//   1. their Trellis name matches exactly one person on the roster of a Core Group their CGL leads;
//   2. failing that, exactly one profile in the whole Planning Center directory has that name.
// A first name alone is never matched in the directory. Names with several matching profiles are
// reported (several_profiles) so the duplicates can be merged in Planning Center; anyone else stays as
// typed until someone links them from their profile.
async function linkCoreMembers(dryRun: boolean, teamIds: string[]) {
  const out = { from_roster: [] as string[], from_directory: [] as string[], several_profiles: [] as string[] };
  if (!teamIds.length) return out;
  const rows = await must(db.from("discipleships").select("leader_id, disciple_id")
    .eq("kind", "core").in("team_id", teamIds).is("removed_on", null));
  if (!rows.length) return out;
  const ids = [...new Set(rows.flatMap((r: any) => [r.leader_id, r.disciple_id]))];
  const people = new Map((await must(db.from("people").select("id, full_name, pco_person_id").in("id", ids))).map((p: any) => [p.id, p]));
  const groups = await must(db.from("core_groups").select("id").in("team_id", teamIds));
  const members = groups.length
    ? await must(db.from("core_group_members").select("core_group_id, external_id, name, role").in("core_group_id", groups.map((g: any) => g.id)))
    : [];
  const taken = new Set((await must(db.from("people").select("pco_person_id").not("pco_person_id", "is", null))).map((p: any) => p.pco_person_id));
  const looked = new Set<string>();
  for (const r of rows) {
    const cgl: any = people.get(r.leader_id), kid: any = people.get(r.disciple_id);
    if (!kid || kid.pco_person_id) continue;
    const key = linkKey(kid.full_name);
    let found = "roster", hits = new Set<string>();
    if (cgl?.pco_person_id) {
      const mine = new Set(members.filter((m: any) => m.role === "leader" && m.external_id === cgl.pco_person_id).map((m: any) => m.core_group_id));
      hits = new Set(members.filter((m: any) => mine.has(m.core_group_id) && linkKey(m.name) === key).map((m: any) => m.external_id));
    }
    if (!hits.size) {
      if (looked.has(kid.id) || key.split(" ").length < 2) continue;
      looked.add(kid.id);
      found = "directory";
      const res = await pcoFetch(`${PEOPLE}/people?where[search_name]=${encodeURIComponent(kid.full_name)}&per_page=25`);
      hits = new Set((res.data as Resource[]).filter((p) =>
        linkKey(String(p.attributes.name ?? "")) === key
        || linkKey(`${p.attributes.first_name ?? ""} ${p.attributes.last_name ?? ""}`) === key
        || linkKey(`${p.attributes.nickname ?? ""} ${p.attributes.last_name ?? ""}`) === key).map((p) => p.id));
    }
    if (hits.size > 1) { if (!out.several_profiles.includes(kid.full_name)) out.several_profiles.push(kid.full_name); continue; }
    if (hits.size !== 1) continue;
    const id = [...hits][0];
    if (taken.has(id)) continue;
    taken.add(id);
    kid.pco_person_id = id;
    (found === "roster" ? out.from_roster : out.from_directory).push(kid.full_name);
    if (!dryRun) await must(db.from("people").update({ pco_person_id: id }).eq("id", kid.id));
  }
  return out;
}

// ---------- sign-in for Core Group Leaders ----------

// A CGL signs in with their primary email address in Planning Center. Until their first sign-in links
// their account, each run copies it to people.email (Planning Center wins over a hand-set address);
// after that their email is left alone. Admins and staff (who sign in with an address an admin set) are never
// touched, and an address already used by someone else in Trellis is reported instead of copied.
async function syncCglEmails(dryRun: boolean, teamIds: string[]) {
  const out = { emails_set: [] as string[], no_email: [] as string[], email_in_use: [] as string[] };
  if (!teamIds.length) return out;
  const cglIds = [...new Set((await must(db.from("discipleships").select("disciple_id").eq("kind", "resource").in("team_id", teamIds)))
    .map((d: any) => d.disciple_id))];
  if (!cglIds.length) return out;
  const cgls = await must(db.from("people").select("id, full_name, email, pco_person_id")
    .in("id", cglIds).is("user_id", null).eq("is_admin", false).not("pco_person_id", "is", null));
  // Staff CGLs sign in with the address an admin set for them, so leave theirs alone.
  const staff = new Set((await must(db.from("staff").select("person_id").in("person_id", cglIds))).map((s: any) => s.person_id));
  for (const p of cgls) {
    if (staff.has(p.id)) continue;
    const emails = (await pcoAll(`${PEOPLE}/people/${p.pco_person_id}/emails?per_page=100`)).data;
    const pick = emails.find((e) => e.attributes.primary) ?? emails[0];
    const address = String(pick?.attributes.address ?? "").trim().toLowerCase();
    if (!address || !address.includes("@")) { out.no_email.push(p.full_name); continue; }
    if (address === p.email) continue;
    const other = await must(db.from("people").select("full_name").eq("email", address).neq("id", p.id).limit(1));
    if (other.length) { out.email_in_use.push(`${p.full_name} (${address} is ${other[0].full_name}'s)`); continue; }
    out.emails_set.push(p.full_name);
    if (!dryRun) await must(db.from("people").update({ email: address }).eq("id", p.id));
  }
  return out;
}

async function must<T = any>(q: PromiseLike<{ data: T | null; error: any }>): Promise<T> {
  const { data, error } = await q;
  if (error) throw new Error(error.message);
  return data as T;
}

// ---------- who is calling ----------

async function caller(req: Request): Promise<string | null> {
  const token = req.headers.get("x-sync-token");
  if (token) {
    const { data } = await db.rpc("check_sync_token", { t: token });
    return data === true ? "cron" : null;
  }
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!jwt) return null;
  const { data: u } = await db.auth.getUser(jwt);
  if (!u?.user) return null;
  const { data: p } = await db.from("people").select("full_name, is_admin").eq("user_id", u.user.id).maybeSingle();
  return p?.is_admin ? `admin: ${p.full_name}` : null;
}

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const who = await caller(req);
  if (!who) return reply({ error: "Only Trellis admins can run the Planning Center sync" }, 401);
  const body = await req.json().catch(() => ({}));
  const dryRun = body?.dryRun === true;

  // One run at a time: skip if another started in the last 10 minutes and has not finished.
  const { data: running } = await db.from("sync_runs").select("id").eq("job", "pco").is("finished_at", null)
    .gte("started_at", new Date(Date.now() - 10 * 60 * 1000).toISOString()).limit(1);
  if (running?.length) return reply({ error: "A sync is already running" }, 409);

  const run = (await must(db.from("sync_runs").insert({ source: who, dry_run: dryRun }).select("id")))[0];
  try {
    const summary = await sync(dryRun);
    await db.from("sync_runs").update({ finished_at: new Date().toISOString(), ok: true, summary }).eq("id", run.id);
    return reply({ ok: true, dryRun, summary });
  } catch (e) {
    const error = e instanceof Error ? e.message : String(e);
    await db.from("sync_runs").update({ finished_at: new Date().toISOString(), ok: false, error }).eq("id", run.id);
    return reply({ ok: false, error }, 500);
  }
});
