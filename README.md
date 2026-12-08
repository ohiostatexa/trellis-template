# Trellis

**A discipleship tracker for campus ministries.** Resource Team Leaders file a short weekly report on each
Core Group Leader they disciple; Core Group Leaders keep a log of the people they disciple and fight for;
admins see the whole ministry at a glance. Optional: Core Group attendance from Planning Center, staff
development, and Spiritual Milestones.

This repository is a **template**: press **Use this template** to make your ministry's own copy, then follow
**[docs/SETUP.md](docs/SETUP.md)**: step by step, with pictures, no programming.

| | |
| --- | --- |
| ![Front page](docs/img/03-home.png) | ![Weekly report](docs/img/07-weekly-report.png) |
| ![A leader's weekly statistics](docs/img/08-weekly-stats.png) | ![Settings](docs/img/20-settings-features.png) |

## What's in the box

- **Front page:** how many leaders, students being discipled and fought for, meetings this week, Bible study
  attendance, conversion and retention of new people, 8-week trends, and a card per Resource Team.
- **Weekly report** (one per Core Group Leader per week, saves as you go): did you meet, what you covered,
  time with Jesus, church, who they met with, who they're fighting for, Planning Center Workflow cards
  moved forward, a leaders'-meeting rating, and a private note. Late and missing reports are flagged.
- **Weekly Statistics** per leader: patterns, averages, weeks at 0, charts against the goal and team average.
- **Core Group Leader pages:** their own discipling and fighting-for lists, a discipleship profile per person
  (meeting log, Core Competencies, prayer requests and praise reports), and their Core Group's attendance.
- **Dashboard** of every leader, every week, with a "needs attention" list; **Comments & Headlines** from
  the reports' notes.
- **Staff development** (optional): Weekly Staff Report, staff profiles, goals, Rocks, assessments
  (StrengthsFinder, Working Genius, APEST, Enneagram) and a Staff Team Map.
- **Spiritual Milestones** (optional): salvations, baptisms and healings, written back to Planning Center.
- **Settings** for admins: your ministry's name, colours and **words**, which features, questions, numbers
  and dashboards show, your Core Competencies, Planning Center names, and export/import of the whole setup
  to share with another ministry. See **[docs/CUSTOMIZING.md](docs/CUSTOMIZING.md)**.
- **Help guides** for each role at `/help/`, and a roster-to-SQL **starter** at `/setup/`.

## How it's built

- **Website:** plain HTML, CSS and JavaScript in `web/`, no build step, served by Cloudflare Pages.
- **Database, sign-in and jobs:** Supabase (Postgres with row-level security, email-code sign-in, Edge
  Functions, pg_cron). Email goes out through Resend.
- **Planning Center:** a nightly sync (`supabase/functions/pco-sync`) and name search / milestone writing
  (`supabase/functions/pco-people`).
- **GitHub Actions:** nightly encrypted database backups, and automatic Edge Function deploys.

![How Trellis fits together](docs/img/architecture.svg)

## Who sees what

The database enforces all of this (`supabase/tests/rls_check.sql` checks it), not just the page.

| Role | How someone gets it | Sees | Edits |
| --- | --- | --- | --- |
| Admin | `people.is_admin` | Everything, including private notes | Everything; only admins create teams and give sign-in access |
| Resource Team Leader (RTL) | A row in `team_leads` | Their own teams, including private notes | Everything on their own teams |
| Discipler | A row in `cgl_disciplers` | One Core Group Leader, as their RTL would | That leader's reports, meetings and lists |
| Staff | A row in `staff` | Their own staff profile, and logs with staff they disciple | Their own staff reports, goals and assessments |
| Core Group Leader (CGL) | Disciple on a `resource` discipleship this school year | Their team's names, their own lists, their disciples' profiles, their Core Group's attendance | Their own lists and disciples' profiles |
| Anyone else | Signed in, none of the above | Nothing | Nothing |

Private notes (a report's note, the "why" for a low rating, check-in notes) are readable only by admins and
that leader's RTLs. Sign-in is by a 6-digit code emailed to an address an admin added; a person's first
sign-in links their account to the `people` row with that email.

## Repository layout

```
web/                     the website (Cloudflare Pages serves this folder)
  index.html             the app
  db.js                  every read and write to Supabase
  ministry.js            default settings (admins change them in the app: Settings)
  config.js              your Supabase URL and publishable key (step 4 of SETUP)
  _headers               security headers; put your project ref in connect-src
  help/                  role guides with screenshots
  setup/                 the roster-to-SQL starter page and CSV template
supabase/
  migrations/            the whole database in one file: run it once on a new project
  functions/             pco-sync (nightly Planning Center sync), pco-people (search, milestones)
  setup/                 schedule_sync.sql, new_school_year.sql, useful_queries.sql
  tests/rls_check.sql    checks every security rule (rolls itself back)
  config.toml            Edge Function settings for deploys
.github/workflows/       backup.yml (nightly, encrypted), deploy-functions.yml
docs/                    SETUP.md, CUSTOMIZING.md and their pictures
tests/db_roundtrip.js    web/db.js against an in-memory stand-in for Supabase
```

## Data model

`seasons` (school years; one `is_current`) → `teams` → `team_leads`, `discipleships`, `core_groups`,
`visitors`. `discipleships.kind` is `resource` (RTL → CGL), `core` (CGL → someone they disciple) or
`fighting_for` (CGL → someone they're praying for and pursuing). A resource discipleship carries
`meetings`, `competency_completions`, weekly `reports` (+ `report_private`) and `checkins`
(+ `checkin_notes`); a core discipleship carries the CGL's profile of that person (`disciple_meetings`,
`disciple_competencies`, `disciple_notes`). Everyone is a row in `people`. Planning Center data lands in
`core_group_*`, `leader_events`/`leader_attendance`, `workflow_cards` and `pco_new_profiles`; each sync run
is logged in `sync_runs`. Staff development uses `staff*` tables; breaks are in `academic_breaks`;
admins' Settings are in `ministry_settings`.

## Some behaviour worth knowing

- **A weekly report** covers Sunday–Saturday and is due a set time after (default the Wednesday after, 5 pm).
  Answering "Yes, we met" adds a meeting to the leader's log unless that week already has one.
- **Breaks pause the stats.** A week with 3+ weekdays in a break drops out of every chart and average, and
  its reports aren't due; day counts (the 14-day "no meeting" alert, 30-day retention) skip break days.
- **The 14-day alert** flags anyone a Core Group Leader disciples with no meeting, logged or reported, in 14
  days.
- **Core Group Leaders sign in with their Planning Center email**: each nightly sync copies it in until their
  first sign-in. Staff and admins keep the address an admin set.
- **Linking to Planning Center:** name boxes search Planning Center as you type; each night the sync also
  links people by exact name, first within the leader's Core Group roster, then the whole directory.

---

Trellis was first built by Ohio State Chi Alpha and is shared so other ministries can use it.
