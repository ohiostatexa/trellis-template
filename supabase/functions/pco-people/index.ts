// Planning Center People link for Trellis milestones.
//
// POST { action: "search", q }     people whose name matches, for the report form's picker
// POST { action: "push", id }      update the profile of the person on milestone `id`:
//                                    water_baptism  -> tick "Baptized in Water"
//                                    spirit_baptism -> tick "Baptized in the Holy Spirit"
//                                    salvation, healing -> add a dated note (or rewrite it after an edit)
// POST { action: "undo", id }      reverse what push did for milestone `id` (before removing it, or
//                                  before re-pointing it at another person or kind): delete the
//                                  note Trellis made; untick a baptism box only if Trellis ticked
//                                  it and no other Trellis milestone still needs it
// POST { action: "status" }        which account the token acts as, and what push would use
// POST { action: "person", pcoId } the Trellis person for a Planning Center person, created (with
//                                  their Planning Center name and link) if Trellis has none yet; for
//                                  adding someone picked from search to a discipling or fighting-for list
// POST { action: "milestones", pcoId } what Planning Center holds on a person's Spiritual Milestones tab
//                                  (the baptism boxes) and their notes in the Spiritual Milestones
//                                  category, leaving out the notes Trellis wrote for its own milestones
//
// Callers: a signed-in admin (only admins report milestones). Resource Team Leaders and Core Group
// Leaders may use search and person, to pick names for their lists. The pg_cron sync token (Vault)
// may call search and status, for checks. Anyone who may see a person in Trellis (their Resource Team
// Leader, discipler or CGL, an admin, themselves) may read that person's milestones.
// Secrets: PCO_APP_ID (or PCO_CLIENT_ID) and PCO_SECRET, shared with pco-sync. Notes go in a note
// category named "Spiritual Milestones" when one exists, otherwise "General".
import { createClient } from "jsr:@supabase/supabase-js@2";

const PEOPLE = "https://api.planningcenteronline.com/people/v2";
// From the ministry settings (Settings → Planning Center); loaded on each call by loadSettings().
let NOTE_CATEGORY = "Spiritual Milestones";
let FIELDS: Record<string, string> = { water_baptism: "baptized_in_water", spirit_baptism: "baptized_in_the_holy_spirit" };
const LABELS: Record<string, string> = {
  salvation: "Salvation", water_baptism: "Water baptism", spirit_baptism: "Baptism in the Holy Spirit", healing: "Healing",
};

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

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function pco(path: string, init: RequestInit = {}, allowMissing = false): Promise<any> {
  const url = path.startsWith("http") ? path : PEOPLE + path;
  for (let attempt = 0; attempt < 5; attempt++) {
    const r = await fetch(url, {
      ...init,
      headers: { Authorization: pcoAuth, "Content-Type": "application/json", ...(init.headers ?? {}) },
    });
    if (r.status === 429) { await sleep((Number(r.headers.get("Retry-After")) || 2) * 1000 + 250); continue; }
    if (r.status === 401) throw new Error("Planning Center rejected the token (check PCO_APP_ID / PCO_SECRET)");
    if (r.status === 403) throw new Error("The Planning Center account behind the token can't edit People profiles");
    if (r.status === 404) { if (allowMissing) return null; throw new Error("That person wasn't found in Planning Center"); }
    if (!r.ok) {
      let detail = "";
      try { detail = (await r.json()).errors?.map((e: any) => e.detail || e.title).join("; ") ?? ""; } catch (_) { /* ignore */ }
      throw new Error(`Planning Center returned ${r.status}${detail ? ": " + detail : ""}`);
    }
    return r.status === 204 ? null : await r.json();
  }
  throw new Error("Planning Center kept rate-limiting the request");
}

async function noteCategory(): Promise<{ id: string; name: string }> {
  const cats = (await pco("/note_categories?per_page=100")).data as any[];
  const pick = cats.find((c) => c.attributes.name.toLowerCase() === NOTE_CATEGORY.toLowerCase())
    ?? cats.find((c) => c.attributes.name === "General") ?? cats[0];
  if (!pick) throw new Error("Planning Center has no note categories");
  return { id: pick.id, name: pick.attributes.name };
}

async function fieldDefinition(slug: string): Promise<string> {
  const defs = (await pco(`/field_definitions?where[slug]=${encodeURIComponent(slug)}`)).data as any[];
  const live = defs.find((d) => !d.attributes.deleted_at);
  if (!live) throw new Error(`Planning Center has no "${slug}" field on the Spiritual Milestones tab`);
  return live.id;
}

function formatDate(iso: string): string {
  const [y, m, d] = iso.split("-").map(Number);
  return new Date(Date.UTC(y, m - 1, d)).toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric", timeZone: "UTC" });
}

// ---------- actions ----------

async function search(q: string) {
  q = (q ?? "").trim();
  if (q.length < 2) return { people: [] };
  const res = await pco(`/people?where[search_name]=${encodeURIComponent(q)}&per_page=8&order=last_name`);
  return {
    people: (res.data as any[]).map((p) => ({
      id: p.id,
      name: p.attributes.name || `${p.attributes.first_name ?? ""} ${p.attributes.last_name ?? ""}`.trim(),
      detail: [p.attributes.membership, p.attributes.status === "inactive" ? "inactive" : null].filter(Boolean).join(" · "),
    })),
  };
}

async function push(id: string, who: Caller) {
  const { data: m, error } = await db.from("milestones")
    .select("*, reporter:reported_by_person(full_name)").eq("id", id).maybeSingle();
  if (error) throw new Error(error.message);
  if (!m) throw new Error("Milestone not found");
  if (!m.pco_person_id) throw new Error("This milestone isn't linked to a Planning Center person");
  if (m.pco_synced_at) return { ok: true, already: true };

  const pid = encodeURIComponent(m.pco_person_id);
  let noteId: string | null = m.pco_note_id;
  let fieldSet: boolean = !!m.pco_field_set;
  try {
    if (FIELDS[m.kind]) {
      const defId = await fieldDefinition(FIELDS[m.kind]);
      const existing = (await pco(`/people/${pid}/field_data?where[field_definition_id]=${defId}`)).data as any[];
      if (existing.length) {
        if (String(existing[0].attributes.value) !== "true") {
          await pco(`/field_data/${existing[0].id}`, { method: "PATCH", body: JSON.stringify({ data: { type: "FieldDatum", attributes: { value: "true" } } }) });
          fieldSet = true;
        }
      } else {
        await pco(`/people/${pid}/field_data`, {
          method: "POST",
          body: JSON.stringify({ data: { type: "FieldDatum", attributes: { field_definition_id: Number(defId), value: "true" } } }),
        });
        fieldSet = true;
      }
    } else {
      const text = `${LABELS[m.kind]} — ${formatDate(m.occurred_on)}, ${m.event}.` +
        (m.notes ? `\n\n${m.notes}` : "") +
        `\n\n(Reported in Trellis${m.reporter?.full_name ? " by " + m.reporter.full_name : ""}.)`;
      if (noteId) {
        // Already has a note (an edit, or a retry after the note was made): rewrite it, never add another.
        await pco(`/people/${pid}/notes/${encodeURIComponent(noteId)}`, { method: "PATCH", body: JSON.stringify({ data: { type: "Note", attributes: { note: text } } }) });
      } else {
        const cat = await noteCategory();
        const note = await pco(`/people/${pid}/notes`, {
          method: "POST",
          body: JSON.stringify({ data: { type: "Note", attributes: { note: text, note_category_id: Number(cat.id) } } }),
        });
        noteId = note.data.id;
      }
    }
    await db.from("milestones").update({ pco_synced_at: new Date().toISOString(), pco_sync_error: null, pco_note_id: noteId, pco_field_set: fieldSet }).eq("id", id);
    return { ok: true };
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    await db.from("milestones").update({ pco_sync_error: msg, pco_note_id: noteId, pco_field_set: fieldSet }).eq("id", id);
    throw e;
  }
}

async function undo(id: string) {
  const { data: m, error } = await db.from("milestones").select("*").eq("id", id).maybeSingle();
  if (error) throw new Error(error.message);
  if (!m) throw new Error("Milestone not found");
  const result = { ok: true, note_deleted: false, unticked: false, left_ticked: false };
  if (!m.pco_person_id) return result;
  const pid = encodeURIComponent(m.pco_person_id);

  if (m.pco_note_id) {
    // Only ever the note Trellis made for this milestone; already gone is fine.
    await pco(`/people/${pid}/notes/${encodeURIComponent(m.pco_note_id)}`, { method: "DELETE" }, true);
    result.note_deleted = true;
  }
  if (FIELDS[m.kind] && m.pco_field_set) {
    const { count } = await db.from("milestones").select("id", { count: "exact", head: true })
      .eq("pco_person_id", m.pco_person_id).eq("kind", m.kind).neq("id", id).not("pco_synced_at", "is", null);
    if (count) {
      result.left_ticked = true; // another Trellis milestone of this kind still stands for this person
    } else {
      const defId = await fieldDefinition(FIELDS[m.kind]);
      const existing = (await pco(`/people/${pid}/field_data?where[field_definition_id]=${defId}`)).data as any[];
      for (const datum of existing) await pco(`/people/${pid}/field_data/${datum.id}`, { method: "DELETE" }, true);
      result.unticked = true;
    }
  }
  await db.from("milestones").update({ pco_synced_at: null, pco_sync_error: null, pco_note_id: null, pco_field_set: false }).eq("id", id);
  return result;
}

async function status() {
  const me = (await pco("/me")).data;
  const cat = await noteCategory();
  const fields: Record<string, string> = {};
  for (const [kind, slug] of Object.entries(FIELDS)) {
    try { fields[kind] = await fieldDefinition(slug); } catch (e) { fields[kind] = "missing"; }
  }
  return {
    token_owner: me.attributes.name,
    people_permissions: me.attributes.people_permissions,
    note_category: cat.name,
    fields,
  };
}

// Find or create the Trellis person linked to Planning Center person `pcoId`.
async function person(pcoId: string) {
  if (!/^\d+$/.test(pcoId)) throw new Error("That isn't a Planning Center person");
  const { data: have, error } = await db.from("people").select("id, full_name").eq("pco_person_id", pcoId).maybeSingle();
  if (error) throw new Error(error.message);
  if (have) return { id: have.id, name: have.full_name, existing: true };
  const p = (await pco(`/people/${encodeURIComponent(pcoId)}`)).data;
  const name = (p.attributes.name || `${p.attributes.first_name ?? ""} ${p.attributes.last_name ?? ""}`).trim();
  const { data: made, error: e2 } = await db.from("people").insert({ full_name: name, pco_person_id: pcoId }).select("id, full_name").single();
  if (e2) throw new Error(e2.message);
  return { id: made.id, name: made.full_name, existing: false };
}

// The Spiritual Milestones tab and notes for one Planning Center person.
async function milestones(pcoId: string, jwt: string) {
  if (!/^\d+$/.test(pcoId)) throw new Error("That isn't a Planning Center person");
  // Only for someone the caller may see in Trellis (the same rule as the profile pages).
  const { data: tp } = await db.from("people").select("id").eq("pco_person_id", pcoId).maybeSingle();
  if (!tp) throw new Error("That person isn't in Trellis");
  const asUser = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
    auth: { persistSession: false }, global: { headers: { Authorization: `Bearer ${jwt}` } },
  });
  const { data: ok } = await asUser.rpc("can_view_person", { pid: tp.id });
  if (ok !== true) throw new Error("You can't see this person's milestones");

  const pid = encodeURIComponent(pcoId);
  const fields: { kind: string; label: string; value: string }[] = [];
  const data = await pco(`/people/${pid}/field_data?include=field_definition&per_page=100`, {}, true);
  if (data) {
    const defs = new Map(((data.included ?? []) as any[]).filter((d) => d.type === "FieldDefinition").map((d) => [d.id, d]));
    for (const f of data.data as any[]) {
      const def = defs.get(f.relationships?.field_definition?.data?.id);
      if (!def || def.attributes.deleted_at) continue;
      // Fields on the Spiritual Milestones tab (the two baptism boxes, and any added there later).
      if (!Object.values(FIELDS).includes(def.attributes.slug) && !(await milestoneTab()).has(String(def.relationships?.tab?.data?.id))) continue;
      const v = String(f.attributes.value ?? "");
      if (!v || v === "false") continue;
      const kind = Object.keys(FIELDS).find((k) => FIELDS[k] === def.attributes.slug) ?? "";
      fields.push({ kind, label: def.attributes.name, value: v === "true" ? "" : v });
    }
  }
  const cat = await noteCategory();
  const mine = new Set(((await db.from("milestones").select("pco_note_id").eq("pco_person_id", pcoId)).data ?? [])
    .map((m: any) => m.pco_note_id).filter(Boolean).map(String));
  const notes = cat.name.toLowerCase() !== NOTE_CATEGORY.toLowerCase() ? [] :
    (((await pco(`/people/${pid}/notes?where[note_category_id]=${cat.id}&order=-display_date&per_page=100`, {}, true))?.data ?? []) as any[])
      .filter((n) => !mine.has(String(n.id)))
      .map((n) => ({ id: n.id, date: String(n.attributes.display_date || n.attributes.created_at || "").slice(0, 10), text: n.attributes.note }));
  return { fields, notes };
}
let tabIds: Set<string> | null = null;
async function milestoneTab(): Promise<Set<string>> {
  if (!tabIds) tabIds = new Set(((await pco(`/tabs?where[slug]=spiritual_milestones`)).data as any[]).map((t) => t.id));
  return tabIds;
}

// ---------- who is calling ----------

type Caller = { kind: "user" | "cron"; userId?: string; isAdmin: boolean; leader?: boolean; jwt?: string };

async function caller(req: Request): Promise<Caller | null> {
  const token = req.headers.get("x-sync-token");
  if (token) {
    const { data } = await db.rpc("check_sync_token", { t: token });
    return data === true ? { kind: "cron", isAdmin: false } : null;
  }
  const jwt = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!jwt) return null;
  const { data: u } = await db.auth.getUser(jwt);
  if (!u?.user) return null;
  const { data: p } = await db.from("people").select("id, is_admin").eq("user_id", u.user.id).maybeSingle();
  if (!p) return null;
  if (p.is_admin) return { kind: "user", userId: u.user.id, isAdmin: true, leader: true, jwt };
  // Resource Team Leaders and Core Group Leaders pick names for their lists.
  const { data: lead } = await db.from("team_leads").select("team_id").eq("person_id", p.id).limit(1);
  const { data: cgl } = await db.from("discipleships").select("id").eq("disciple_id", p.id).eq("kind", "resource").limit(1);
  return { kind: "user", userId: u.user.id, isAdmin: false, leader: !!(lead?.length || cgl?.length), jwt };
}

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

async function loadSettings() {
  const { data } = await db.from("ministry_settings").select("settings").eq("id", 1);
  const pco = (data && data[0] && data[0].settings && data[0].settings.pco) || {};
  if (pco.milestoneNoteCategory) NOTE_CATEGORY = pco.milestoneNoteCategory;
  FIELDS = {
    water_baptism: pco.waterBaptismField || "baptized_in_water",
    spirit_baptism: pco.spiritBaptismField || "baptized_in_the_holy_spirit",
  };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  await loadSettings().catch(() => {});
  const who = await caller(req);
  if (!who) return reply({ error: "Sign in to Trellis to use this" }, 401);
  const body = await req.json().catch(() => ({}));
  try {
    if (body.action === "milestones") {
      if (who.kind !== "user") return reply({ error: "Sign in to see milestones" }, 401);
      return reply(await milestones(String(body.pcoId ?? ""), who.jwt!));
    }
    if (who.kind === "user" && !who.leader) return reply({ error: "Only Trellis admins, Resource Team Leaders and Core Group Leaders can use this" }, 403);
    if (body.action === "search") return reply(await search(body.q));
    if (body.action === "person") {
      if (who.kind !== "user") return reply({ error: "Sign in to add people" }, 401);
      return reply(await person(String(body.pcoId ?? "")));
    }
    if (!who.isAdmin && who.kind === "user") return reply({ error: "Only Trellis admins can change Planning Center" }, 403);
    if (body.action === "status") return reply(await status());
    if (body.action === "undo") {
      if (who.kind !== "user") return reply({ error: "Sign in to change Planning Center" }, 401);
      return reply(await undo(String(body.id ?? "")));
    }
    if (body.action === "push") {
      if (who.kind !== "user") return reply({ error: "Sign in to send milestones to Planning Center" }, 401);
      return reply(await push(String(body.id ?? ""), who));
    }
    return reply({ error: "Unknown action" }, 400);
  } catch (e) {
    return reply({ error: e instanceof Error ? e.message : String(e) }, 502);
  }
});
