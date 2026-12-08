# Setting up Trellis for your ministry

This guide takes you from nothing to a live Trellis at your own address, with sign-in by email, a nightly
Planning Center sync, and nightly encrypted backups. Plan on **2–3 hours** the first time, spread over a day
or two because DNS changes take time to spread. No programming is needed: you copy, paste and click.

**Two kinds of pictures in this guide.** Pictures of *Trellis itself* are real screenshots (with made-up
people). Pictures of *Supabase, GitHub, Cloudflare, Resend, Planning Center and your DNS host* are
**illustrations**: they show the labels to look for and number the clicks in order, but those sites
change their look often, so your screen won't match exactly. When in doubt, look for the bold words.

![How Trellis fits together](img/architecture.svg)

## Contents

1. [Before you start](#1-before-you-start)
2. [Get your own copy on GitHub](#2-get-your-own-copy-on-github)
3. [Set up Supabase (the database)](#3-set-up-supabase-the-database)
4. [Point the app at your database](#4-point-the-app-at-your-database)
5. [Put it on the web with Cloudflare Pages](#5-put-it-on-the-web-with-cloudflare-pages)
6. [Your own address: the CNAME](#6-your-own-address-the-cname)
7. [Sign-in emails with Resend](#7-sign-in-emails-with-resend)
8. [Populate Trellis and sign in](#8-populate-trellis-and-sign-in)
9. [Connect Planning Center](#9-connect-planning-center)
10. [Backups](#10-backups)
11. [Syncs: what runs on its own, and how to check it](#11-syncs-what-runs-on-its-own-and-how-to-check-it)
12. [Customize it for your ministry](#12-customize-it-for-your-ministry)
13. [Starting a new school year](#13-starting-a-new-school-year)
14. [Other things you'll want to know](#14-other-things-youll-want-to-know)
15. [Troubleshooting](#15-troubleshooting)

---

## 1. Before you start

**Accounts you'll make (all free to start):**

| Service | What it does for Trellis | Sign up |
| --- | --- | --- |
| GitHub | Holds your copy of the code; runs backups and deploys | github.com |
| Supabase | The database, sign-in, and the Planning Center sync | supabase.com |
| Cloudflare | Serves the website | dash.cloudflare.com |
| Resend | Sends the sign-in codes from your own address | resend.com |
| Planning Center | Optional: Core Group rosters, attendance, Workflows | you already have it |

**You'll also need:** access to your domain's DNS (wherever `yourministry.org` is managed: Bluehost,
GoDaddy, Squarespace, Google, Cloudflare…), and a password manager to keep the secrets you'll create.

**Make one shared login for the ministry** (for example `trellis@yourministry.org`) and use it for every
account above, so Trellis doesn't depend on one person's personal accounts when staff change.

**What it costs.** Each service has a free plan. Two things to know about free plans:

- Supabase's free plan **keeps no backups** (step 10 sets up your own) and may **pause a project after a
  week with no activity** (during summer, say). Everyday use and the nightly sync normally keep it awake;
  if it does pause, open the project in Supabase and press **Restore**. Supabase's paid plan removes both
  limits. Check supabase.com/pricing for today's limits.
- Resend's free plan sends far more sign-in emails per day than a campus ministry needs.

**Keep a "Trellis secrets" note in your password manager** as you go. You'll collect:
database password · project ref · publishable key · Resend API key · Planning Center Application ID and
Secret · backup passphrase · Supabase access token.

> **Never paste a secret into a file in the repository.** The only values that go in files are the
> Project URL and the *publishable* key (step 4), which are meant to be public. Everything else goes in
> the Supabase or GitHub *secrets* screens.

---

## 2. Get your own copy on GitHub

1. Sign in to GitHub with your ministry's account.
2. Open the Trellis template you were given (for example `github.com/<who-shared-it>/trellis-template`).
3. Press **Use this template → Create a new repository**.
4. Owner: your ministry's account. Name: `trellis`. Choose **Private**. Press **Create repository**.

![GitHub: Use this template](img/gh-template.svg)

You now have your own copy. Everything below changes *your* copy, never the template.

**Editing files on GitHub, without installing anything:** open a file, press the pencil (**Edit**), make
the change, then **Commit changes… → Commit directly to the main branch → Commit changes**. That's how
you'll edit `web/config.js` and `web/ministry.js` below.

---

## 3. Set up Supabase (the database)

### 3a. Create the project

1. At supabase.com, sign in (you can use **Continue with GitHub**), and create an **organization** named
   after your ministry.
2. Press **New project**. Name it `trellis`, press **Generate a password** and **save it** in your
   password manager (you'll need it for backups), pick the region nearest your campus, and press
   **Create new project**. It takes a minute or two.

![Supabase: New project](img/sb-new-project.svg)

### 3b. Create every table (one paste)

1. In your project, open **SQL Editor → New query**.
2. In GitHub, open `supabase/migrations/20260101000000_trellis_schema.sql`, press **Raw**, select all,
   copy, and paste it into the SQL editor.
3. Press **Run**. You should see *Success. No rows returned*.

![Supabase: SQL editor](img/sb-sql-editor.svg)

That one file creates every table, the row-level security that decides who sees what (private notes
stay private), and the functions the app uses. It holds no people.

**Optional check:** paste and run `supabase/tests/rls_check.sql` the same way. It builds a few throwaway
people and teams, tests over 100 rules, and always ends in an "error" that starts `RLS_RESULTS 104 / 104`
(it undoes itself). Two equal numbers mean every check passed.

---

## 4. Point the app at your database

1. In Supabase, open **Project Settings → API Keys** (or press **Connect** at the top). Copy the
   **Project URL** and the **Publishable key**.

   ![Supabase: API keys](img/sb-api-keys.svg)

2. The part of the URL before `.supabase.co` is your **project ref** (e.g. `abcdefghijklmnop`). Save it.
3. In GitHub, edit **`web/config.js`** and replace the two placeholders:

   ```js
   window.TRELLIS_CONFIG = {
     supabaseUrl: "https://abcdefghijklmnop.supabase.co",
     supabaseKey: "sb_publishable_…"
   };
   ```

4. Edit **`web/_headers`** and replace both `YOUR-PROJECT-REF` with your project ref (this is the site's
   security policy: it lets the page talk only to your database).
5. Optional now, easy later: edit **`web/ministry.js`** and fill in your ministry's name, tagline and
   school under `ministry:`. (Everything in that file can also be changed in the app's **Settings** page.)
6. Commit each change.

---

## 5. Put it on the web with Cloudflare Pages

1. At dash.cloudflare.com, open **Workers & Pages → Create application → Pages → Import an existing Git
   repository** (it may say **Connect to Git**). Choose **Pages**, not a Worker: a Pages project lets your
   domain's DNS stay where it is today.
2. Connect your GitHub account when asked (you can allow just the `trellis` repository), pick
   `your-ministry/trellis`, and press **Begin setup**.

   ![Cloudflare: create a Pages project](img/cf-create.svg)

3. Build settings: Framework preset **None**, Build command **empty**, Build output directory **`web`**.
   Press **Save and Deploy**.

   ![Cloudflare: build settings](img/cf-build.svg)

4. In a minute it's live at an address like `https://trellis-xxx.pages.dev`. Open it: you should see
   the Trellis sign-in page with your ministry's name.

From now on, **every change you commit on GitHub goes live by itself** within a minute or two.

---

## 6. Your own address: the CNAME

You'll serve Trellis at a subdomain such as `trellis.yourministry.org`.

1. In Cloudflare, open your Pages project → **Custom domains → Set up a custom domain**, type
   `trellis.yourministry.org`, and continue. Cloudflare shows the record it needs.

   ![Cloudflare: custom domain](img/cf-domain.svg)

2. At your DNS host (wherever your domain is managed), add a **CNAME** record:

   | Type | Host / Name | Points to / Value | TTL |
   | --- | --- | --- | --- |
   | CNAME | `trellis` | `trellis-xxx.pages.dev` (your project's address) | Automatic |

   ![DNS: CNAME record](img/dns-cname.svg)

3. Back in Cloudflare, press **Activate domain**. It turns **Active** once DNS has spread (minutes, up to a
   day) and Cloudflare adds the https certificate by itself.
4. In Supabase, open **Authentication → URL Configuration**. Set **Site URL** to
   `https://trellis.yourministry.org` and add the Redirect URL `https://trellis.yourministry.org/**`.

   ![Supabase: URL configuration](img/sb-auth-url.svg)

If your domain's DNS is already on Cloudflare, step 2 happens for you.

---

## 7. Sign-in emails with Resend

Trellis has no passwords: people type their email, get a **6-digit code**, and type it in. (Codes, not
links, because many school and church email systems "click" every link to scan it, which would use the
link up before the person sees it.) Supabase's built-in email only reaches your own team and only a few
an hour, so Trellis sends through Resend from your own domain.

### 7a. Verify your domain in Resend

1. At resend.com, open **Domains → Add domain** and enter `yourministry.org` (or a subdomain such as
   `mail.yourministry.org` if your main domain's email is complicated).
2. Resend lists a few DNS records (an MX and some TXT records). Add each one at your DNS host exactly as
   shown, then press **Verify DNS Records**. It turns **Verified** once DNS spreads.

![Resend: add a domain](img/resend-domain.svg)

### 7b. Make an API key

**API Keys → Create API key**, name it `Trellis sign-in emails`, permission **Sending access**, your
domain. Copy the key (`re_…`); it's shown once.

![Resend: API key](img/resend-key.svg)

### 7c. Tell Supabase to send through Resend

In Supabase, **Authentication → Emails → SMTP Settings**:

| Field | Value |
| --- | --- |
| Enable custom SMTP | on |
| Sender email | `trellis@yourministry.org` (any address on the verified domain) |
| Sender name | `Trellis` |
| Host | `smtp.resend.com` |
| Port | `465` |
| Username | `resend` |
| Password | your Resend API key |

![Supabase: SMTP settings](img/sb-smtp.svg)

(Resend also offers a one-click **Integrations → Supabase** that fills this in for you.)

While you're there, raise **Authentication → Rate Limits → emails per hour** to something like 100, so a
whole leaders' meeting can sign in at once.

### 7d. Send codes, not links

In **Authentication → Emails → Templates**, open **Magic Link**, then **Confirm signup**. In each, replace
the message with one that shows the code and contains **no link**:

```html
<h2>Your Trellis sign-in code</h2>
<p>Enter this code in Trellis: <b>{{ .Token }}</b></p>
<p>It works for one hour. If you didn't ask for it, you can ignore this email.</p>
```

Subject: `Your Trellis sign-in code`. Save each.

![Supabase: email templates](img/sb-email-templates.svg)

---

## 8. Populate Trellis and sign in

Trellis only lets in people whose email is on its roster, so you load the roster first. The **Trellis
starter** page turns a spreadsheet into one SQL script.

### 8a. Fill in the roster

1. Open `https://trellis.yourministry.org/setup/` and press **Download the template (CSV)**, or start
   from `web/setup/roster-template.csv`.
2. Fill it in with Excel or Google Sheets: one row per person per role.

   | Column | What goes in it |
   | --- | --- |
   | `role` | `admin` (sees and edits everything), `rtl` (Resource Team Leader), `cgl` (Core Group Leader) or `staff`. Two roles = two rows. |
   | `full_name` | First and last name, spelled as in Planning Center |
   | `email` | Their sign-in address. Required for admins, RTLs and staff; optional for CGLs (the nightly Planning Center sync fills theirs in) |
   | `team` | rtl and cgl rows: the Resource Team's name |
   | `discipled_by` | cgl rows: the RTL who disciples them. staff rows: who disciples them on staff |
   | `co_leader` | cgl rows: who they co-lead a Core Group with |
   | `staff_status` | staff rows: e.g. Career, Associate, Intern |

   You need at least **one admin row** (you). The rest can come later.

3. Save it as **CSV**.

### 8b. Turn it into SQL and run it

1. On the starter page, fill in the school year (name, first and last day), choose your CSV, and list
   your breaks (weeks with no classes: stats pause and reports aren't due).

   ![The Trellis starter page](img/s-starter-form.png)

2. Press **Make the SQL**. Read the list under the summary: it flags anything to fix (a CGL whose RTL isn't
   on their team, an admin with no email…). Fix the spreadsheet and make it again until it says
   *looks good*.

   ![The SQL it makes](img/s-starter-output.png)

3. Press **Copy SQL**, paste it into Supabase's **SQL Editor → New query**, and **Run**. The last result
   shows how many people, teams and leaders are there now. It's safe to run again after you change the
   spreadsheet: nobody is added twice.

Nothing leaves your browser on the starter page, and the SQL holds only names and emails.

### 8c. Sign in

Open `https://trellis.yourministry.org`, type your email, press **Email me a code**, and type the code.

![Sign in](img/01-sign-in.png)

You'll land on the front page. With few or no reports yet the numbers start at zero; they fill in as your
leaders use it.

![The front page](img/03-home.png)

### 8d. Adding and changing people later

- **In the app (admins, with Edit on):** add a Resource Team at the bottom of the front page; on a team,
  add Resource Team Leaders, Core Group Leaders and Core Group pairings; on a report, add the people a
  leader disciples or fights for.

  ![Edit mode on a team](img/09-team-edit.png)

- **Giving someone sign-in access, making admins, disciplers and staff:** run the matching line from
  `supabase/setup/useful_queries.sql` in the SQL editor, or add rows to your spreadsheet and run the
  starter again.
- **Core Group Leaders** don't need an email from you once Planning Center is connected: each night the
  sync copies their primary email from Planning Center.

**Tell your leaders:** the address, that sign-in is by emailed code, and point them to **Help** at the top
of every page, which has a quick guide and a full guide for each role.

---

## 9. Connect Planning Center

Optional, but it's what fills in Core Group attendance, visitors, Workflows, conversion and retention, and
leader meeting attendance, and lets name boxes search Planning Center as you type.

### 9a. What Trellis expects in Planning Center

- A **group type** holding every Core Group (e.g. *Core Groups*), with each group's leaders marked as
  leaders. Trellis matches a group to a team through its leaders' names.
- Optional: a group type of **Resource Teams** whose events (e.g. *Resource Team Meeting*) take attendance,
  and **one group every leader is in** (e.g. *Core Group Leaders*) whose events (e.g. *Leaders Meeting*)
  take attendance.
- Optional: **People → Workflows** for following up new contacts, with cards assigned to leaders.
- Optional, for Spiritual Milestones: a People tab with **Baptized in Water** / **Baptized in the Holy
  Spirit** checkboxes and a note category named **Spiritual Milestones**.

![Planning Center names](img/pco-names.svg)

Whatever you call these, you'll type the names into **Trellis → Settings → Planning Center** (step 9e).

### 9b. Make a personal access token

Sign in to Planning Center **as someone with Groups access and People Editor (or Manager) access**: the
token can do exactly what that person can, and stops working if that person's account is removed, so a
shared ministry login is best. Go to `api.planningcenteronline.com/personal_access_tokens`, press
**Create token**, describe it as *Trellis sync*, and copy the **Application ID** and **Secret**.

![Planning Center: personal access token](img/pco-token.svg)

### 9c. Give the token to Supabase

Supabase → **Edge Functions → Secrets**: add `PCO_APP_ID` (the Application ID) and `PCO_SECRET` (the
Secret).

![Supabase: Edge Function secrets](img/sb-secrets.svg)

### 9d. Deploy the two Edge Functions (from GitHub, no installs)

The sync (`pco-sync`) and the name search / milestone writer (`pco-people`) run inside Supabase. A GitHub
workflow in your repository deploys them.

1. Supabase → your account (top right) → **Access Tokens → Generate new token**, named *GitHub deploys for
   Trellis*. Copy it (`sbp_…`).

   ![Supabase: access token](img/sb-token.svg)

2. GitHub → your repository → **Settings → Secrets and variables → Actions → New repository secret**. Add
   `SUPABASE_ACCESS_TOKEN` (that token) and `SUPABASE_PROJECT_REF` (your project ref).

   ![GitHub: repository secrets](img/gh-secrets.svg)

3. GitHub → **Actions → Deploy Edge Functions → Run workflow**. When it turns green, Supabase → Edge
   Functions lists `pco-sync` and `pco-people`. After this, any change to `supabase/functions/` deploys
   by itself.

### 9e. Tell Trellis your Planning Center names

In Trellis: **Settings → Planning Center**. Type the group type, group, event and workflow names exactly
as they are in Planning Center, and **Save settings**. Leave a box empty to skip that part.

![Settings: Planning Center](img/20-settings-pco.png)

### 9f. Turn on the nightly sync

1. In Supabase's SQL editor, open `supabase/setup/schedule_sync.sql`, replace `YOUR-PROJECT-REF`, and
   **Run**. It schedules the sync for 08:00 UTC every night and starts a dry run.
2. In Trellis (admin), turn **Edit** on; at the bottom of the front page, the **Planning Center** box has
   **Sync now**. Press it, and read what it brought in.

The run summary (Supabase: `select * from sync_runs order by id desc limit 1;`) lists groups it couldn't
place on a team (`unmatched`), leaders it linked to Planning Center, and names with more than one
Planning Center profile, for you to merge there.

---

## 10. Backups

Your database holds pastoral notes about students: it needs backups, and they must stay private. The
included workflow exports everything **every night at 09:17 UTC**, encrypts it with a passphrase only you
know, and keeps each night's file for 90 days in GitHub. Nothing is committed to the repository.

1. Supabase → **Connect → Connection String → Session pooler**. Copy it and put your database password in
   place of `[YOUR-PASSWORD]`. (Use the *Session pooler*: GitHub can't reach the direct connection.)

   ![Supabase: session pooler connection string](img/sb-connect.svg)

2. Make up a long passphrase and save it in your password manager. **Without it the backups can't be
   opened.**
3. GitHub → **Settings → Secrets and variables → Actions**: add `SUPABASE_DB_URL` (the connection string)
   and `BACKUP_PASSPHRASE`.
4. GitHub → **Actions → Database backup → Run workflow**. It should turn green in a minute or two; the run's
   **Artifacts** has `trellis-YYYY-MM-DD`.

![GitHub: run the backup](img/gh-actions.svg)

GitHub emails the repository's owner if a nightly run fails. Run it by hand before anything risky (a big
import, SQL by hand).

**Restoring** (into a new Supabase project, or the same one after a disaster), on a computer with `gpg`
and `psql`:

```sh
gpg -d trellis-YYYY-MM-DD.tar.gz.gpg | tar -xzf -        # asks for the passphrase
psql "$NEW_DB_URL" --single-transaction --variable ON_ERROR_STOP=1 \
  --file roles.sql --file schema.sql \
  --command 'SET session_replication_role = replica' --file data.sql
```

Then set the Edge Function secrets again, re-run `supabase/setup/schedule_sync.sql` if the nightly job is
missing (`select * from cron.job;`), redo step 7 (SMTP and templates) and step 6.4 for a new project, and
update `web/config.js` and `web/_headers` if the project changed.

---

## 11. Syncs: what runs on its own, and how to check it

| What | When | Where it runs | How to check |
| --- | --- | --- | --- |
| Website deploy | Every commit to `main` | Cloudflare Pages | Cloudflare → your project → Deployments |
| Planning Center sync | Nightly 08:00 UTC, or **Sync now** | Supabase (pg_cron → `pco-sync`) | Front page Planning Center box (Edit on), or `select * from sync_runs order by id desc limit 5;` |
| Core Group Leader sign-in emails | With each Planning Center sync | `pco-sync` | The run summary's `sign_in` |
| Edge Function deploy | When `supabase/functions/` changes | GitHub Actions | Actions → Deploy Edge Functions |
| Database backup | Nightly 09:17 UTC | GitHub Actions | Actions → Database backup |
| Milestones → Planning Center | When an admin saves one | `pco-people` | The milestone shows "Planning Center updated" or **Retry** |

**Changing the sync time:** `select cron.alter_job((select jobid from cron.job where jobname = 'trellis-pco-sync'), schedule := '0 10 * * *');`
(times are UTC). Move the backup's `cron:` line in `.github/workflows/backup.yml` to stay after it.

**Rotating the Planning Center token:** make a new one, replace `PCO_APP_ID` and `PCO_SECRET` in Supabase,
delete the old token. Nothing else changes.

---

## 12. Customize it for your ministry

Everything below is in the app: admins press **Settings** (top right). It's covered in detail in
[CUSTOMIZING.md](CUSTOMIZING.md). In short:

- **Ministry & look:** name, tagline, logo, colours, school, calendar.
- **Words:** say *Small Group Leader* instead of *Core Group Leader*, *Coach* instead of *Resource Team
  Leader*, and every page follows.
- **Features:** turn off anything you don't use: Planning Center, Workflows, Staff development, Spiritual
  Milestones, the Dashboard…
- **Weekly report:** which questions it asks, when it's due, your weekly goal, the rating question.
- **Dashboards & stats:** which numbers show on the front page, each leader's Weekly Statistics, and the
  Dashboard.
- **Core Competencies:** your discipleship topics, with links to your materials.
- **Export & import:** download your settings as a file and give it to another ministry, or load theirs.

![Settings: features](img/20-settings-features.png)

---

## 13. Starting a new school year

Leaders change every fall. Trellis handles this with **school years**: each year has its own Resource
Teams and leader assignments, and Trellis shows whichever year is *current*. Starting a new one takes
about an hour, once a year, and nothing from last year is deleted.

### What carries over and what starts fresh

| Carries over automatically | Starts fresh with the new year |
| --- | --- |
| Everyone's name, email and sign-in | Resource Teams, their leaders and Core Group pairings |
| Admins (unless you choose otherwise) | Weekly reports, meeting counts and stats |
| Staff profiles, reports, goals and assessments | Bible study attendance and visitor counts (from the first sync after the switch) |
| Settings (your words, features, questions, competencies) | Who counts as a Resource Team Leader or Core Group Leader |
| Breaks you've already entered | |
| Last year's teams, reports and notes: kept in the database, just no longer shown | |

**You choose, item by item,** what a returning Core Group Leader keeps from last year. Each is its own
box on the starter page, all ticked to start with:

| Box | What it keeps |
| --- | --- |
| Discipling list | The people they disciple |
| Fighting-for list | The people they're praying for and pursuing |
| Meeting log | Each discipled person's past meetings |
| Notes | Prayer requests, praise reports and other notes |
| Core Competencies | Topics already checked off with each person |

The last three belong to a person on the discipling list, so they come only with it. Anything unticked
starts empty this year and stays with last year; nothing is deleted.

Someone who led last year but isn't on this year's roster can still sign in, but (unless they're staff or
an admin) sees nothing until you give them a role again. That's what you want for leaders who graduated
or stepped down.

### When to do it

After last year's final reports are in (they disappear from view the moment you switch) and before your
new leaders start meeting, usually **late summer, a week or two before fall leader training**. Until you
switch, Trellis keeps showing last year.

### Step by step

1. **Back up first.** GitHub → **Actions → Database backup → Run workflow**, and wait for it to turn green
   ([step 10](#10-backups)).
2. **Update Planning Center.** Make sure each Core Group for the new year has its new leaders marked as
   leaders, and archive groups that ended. Trellis files a group under a team by matching its leaders'
   names to that team's Core Group pairings, so the names need to agree.
3. **Open the starter page** (`/setup/`) and choose **Starting a new school year**.

   ![Choose "Starting a new school year"](img/ny2-mode.png)

4. **Fill in the new school year** (e.g. `2027-2028`, July 1 to June 30). Set **New profiles count from**
   to where conversion and retention should start counting (usually the end of the last spring
   semester). Then tick what returning Core Group Leaders keep.

   ![The new school year, and what returning leaders keep](img/ny2-year.png)

5. **Start from this year's roster.** The page shows a query: press **Copy query**, run it in Supabase
   (**SQL Editor → New query → Run**), and press **Export → Download CSV** above the results. You get this
   year's whole roster (admins, staff, Resource Team Leaders and Core Group Leaders, with their teams,
   disciplers and co-leaders) in the starter's format. The same query is in
   `supabase/setup/export_roster.sql`.

   ![Start from this year's roster](img/ny2-roster.png)

6. **Make next year's changes in the spreadsheet** (Excel or Google Sheets):
   - **Graduating or stepping down:** delete their rows.
   - **Newly commissioned leaders:** add a `cgl` (or `rtl`) row with their team and who disciples them. A
     student who's now a leader is matched to their existing record by name, so their history follows them.
   - **New teams and moves:** change `team`, `discipled_by` and `co_leader`. A Core Group with three
     leaders lists the other two in `co_leader`, separated by `;`.
   - **Staff leaving:** delete their `staff` row. With **Staff not on this roster leave staff** ticked
     (the default), they come off the Staff page; their reports and profile are kept.
   - **New staff:** add a `staff` row with their email, `staff_status`, and who disciples them.
   - **Admins:** add rows for new admins. To remove admins, delete their rows and tick **Admins not on
     this roster stop being admins**.

   Save it as CSV and choose it on the starter page, then list the new year's breaks.
7. **Make the SQL, check it, run it.** Press **Make the SQL**, fix anything it flags, then **Copy SQL** and
   run it in Supabase's SQL Editor. It creates the new year, **makes it the current one**, builds the
   teams, updates staff, and carries over what you ticked. Running it again after a fix is safe.
8. **Look it over in Trellis.** Reload. The header shows the new year. Open each team and check the
   leaders and Core Group pairings (Edit on to fix anything). A returning leader's page shows what you
   carried over.

   ![A returning Core Group Leader in the new year](img/ny-cgl.png)

9. **Sync Planning Center.** Edit on → front page → **Planning Center → Sync now**. Each Core Group is filed
   under its new team. Read the summary: any group listed as *unmatched* has leaders that don't match a
   pairing, so fix the pairing or the name, and sync again. New Core Group Leaders' emails come in from
   Planning Center with this sync, so they can sign in.
10. **Review Settings, then tell your leaders.** It's a good moment to update the report questions, the
    weekly goal, and your Core Competencies. Same address and same sign-in for everyone; new leaders sign
    in with the email Planning Center has for them. Point everyone to **Help**.

**Mid-year changes** (a leader steps down in January, a new staff member joins) don't need a new school
year: change them on the team page with Edit on, or with `supabase/setup/useful_queries.sql`.

**Changed your mind?** To go back to last year's view, run
`update public.seasons set is_current = (name = '2026-2027');` with last year's name. Nothing is lost
either way.

---

## 14. Other things you'll want to know

**Breaks.** Add each year's breaks (in the starter, or `useful_queries.sql`). A week with 3+ weekdays in a
break drops out of every chart and average, and its reports aren't due.

**Your logo and app icon.** Put your logo (PNG or SVG) in `web/`, then set **Settings → Ministry & look →
Logo** to `/your-logo.png`. To change the home-screen icon, replace the files in `web/icons/` with yours
(same names and sizes).

**Help guides.** `web/help/` holds a quick and a full guide for each role, with screenshots using made-up
names. They describe Trellis's default words and features; if you've changed many, edit the text there.

**Who can see what.** Admins see everything. Resource Team Leaders see their own teams, including private
notes. Core Group Leaders see their own lists and the profiles of people they disciple. Staff see their own
staff profile. The database enforces this, not the page, so it holds even if someone pokes at the site.

**Hand-offs.** Keep at least two admins. Put all accounts under a shared ministry login, and the secrets
in a shared password-manager vault, so Trellis survives a staff transition.

**Getting updates from the template.** If the template you copied gets improvements, compare and copy the
changed files into your repository (GitHub: open the template's commit, view the files, and apply the same
edits). Your `web/config.js`, `web/_headers` and saved Settings are yours and should be kept.

**Running the tests** (optional, for anyone changing code): `node` can run `tests/db_roundtrip.js`
(see the top of the file); `supabase/tests/rls_check.sql` checks the security rules.

---

## 15. Troubleshooting

| What you see | What to do |
| --- | --- |
| "Couldn't reach Trellis" | `web/config.js` has the wrong URL or key, or `web/_headers` still says `YOUR-PROJECT-REF`. Fix, commit, wait a minute, reload. |
| Sign-in: "Couldn't send the code" | Check Supabase → Authentication → Emails → SMTP; the Resend domain must be **Verified**. Supabase → Logs → Auth shows the reason. |
| The code email never arrives | Check spam; check Resend → Emails for the message and any bounce; raise Supabase's emails-per-hour limit. |
| The email has a link, not a code | Redo step 7d for **both** Magic Link and Confirm signup. |
| "You're signed in, but don't have access yet" | That email isn't on anyone's `people` row. Add it (useful_queries.sql), then reload. |
| Someone can sign in but sees nothing | They're on the roster but have no role this school year: add them to a team, as staff, or as admin. |
| Planning Center box: "Missing secrets" | Set `PCO_APP_ID` and `PCO_SECRET` (step 9c). |
| "Planning Center has no group type named …" | Fix the name in Settings → Planning Center to match exactly. |
| Groups listed as `unmatched` | A Core Group's leaders don't match any team's pairings. Add or fix the pairing on the team (Edit on), or the leader's name. |
| A leader shows no attendance | They aren't linked to Planning Center: link them (useful_queries.sql) or fix the name spelling. |
| The site didn't change after a commit | Cloudflare → Deployments: look for a failed build. Reload the page (Trellis shows "Trellis has been updated" to open tabs). |
| Backup workflow failed | Usually the connection string: use the *Session pooler* one, with the password filled in. |
| Supabase project paused | Open it in Supabase and press **Restore**. |
| New school year: a team shows no Bible study attendance | Run **Sync now**, then check the summary for *unmatched* groups and fix that team's pairings. |
| New school year: a returning leader's lists are empty | They weren't a Core Group Leader in the previous year, or their name is spelled differently. Add the names on their page (Edit on). |
