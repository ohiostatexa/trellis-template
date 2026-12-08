# Customizing Trellis

Trellis was built for one campus ministry, so out of the box it speaks that ministry's language (Resource
Teams, Core Groups, Core Group Leaders) and tracks what that ministry tracks. Almost all of that can be
changed without touching code, from the **Settings** page.

- **Who:** admins only. The **Settings** button is at the top of every page.
- **Who sees the change:** everyone, the next time they open or reload Trellis.
- **Where it's kept:** one row in the database (`ministry_settings`). Only what you change is stored; the
  rest comes from the defaults in `web/ministry.js`, so you can also set defaults there before launch.
- **Nothing is deleted** by turning something off. Hidden questions, tiles and features keep their data,
  and come back as they were if you turn them on again.

![Settings](img/20-settings-general.png)

## Ministry & look

Name, tagline, app name and subtitle (header, browser tab, sign-in page, footer), your logo, your
campus or school (used in "State University break"), who people should ask for help, and the Help link.

**Colours:** the main colour, a darker shade and a highlight. Press **default** to go back to Trellis
green and gold.

**Calendar:** the month your school year starts, the time zone the nightly sync uses for dates, and your
word for "break".

**Leaders discipled directly by staff:** tick any team that isn't really a Resource Team (one staff member
discipling a few leaders). Those teams get their own heading on the front page.

## Words

Every page uses your words instead of Trellis's. Type your word next to Trellis's; leave a box empty to
keep Trellis's word.

![Words, filled in](img/21-words-filled.png)

Plurals and lowercase follow automatically ("Core Group Leaders" → "Small Group Leaders", "resource
teams" → "coaching teams", "RTLs" → "Coaches"). Longer phrases win over shorter ones, so "Core Group
Leader" and "Core Group" can each have their own word. The last row adds any other word or phrase.

The result, on a team page and a weekly report:

![After: a team page in the ministry's words](img/23-relabeled-team.png)

![After: the front page in the ministry's words](img/22-relabeled-home.png)

**Good to know:**

- Names you type are yours and are never changed: a team you named "Riley's Resource Team" keeps that
  name. Rename it (Edit on) if you like.
- The Settings page itself always uses Trellis's words, so you can always find a term to change it.
- The words change on screen only. The database, the help guides in `web/help/` and email templates keep
  their own wording; edit those files if you want them to match.

## Features

Turn whole parts of Trellis on or off for everyone.

![Features](img/20-settings-features.png)

| Feature | Off means |
| --- | --- |
| Planning Center | No rosters, Bible study attendance, visitors, or the Sync now box. Use this if you don't use Planning Center. |
| Planning Center Workflows | No Workflow question on the weekly report. |
| Conversion and retention | No conversion and retention rates on the admin front page. |
| Leader meeting attendance | No "Leader meetings" tile in a leader's Weekly Statistics. |
| Spiritual Milestones | No milestones log on the Dashboard or profiles. (Off by default.) |
| Staff development | No Staff button: no Weekly Staff Report, staff profiles, goals, Rocks or assessments. (Off by default.) |
| Staff Team Map | No team map of everyone's assessments (with Staff development on). |
| Dashboard / Comments & Headlines | Those buttons disappear. |
| Search bar | No name search at the top. |
| Report an issue | No footer button. |

## Weekly report

The report each Resource Team Leader fills in for each Core Group Leader.

![Weekly report settings](img/24-report-settings.png)

- **Weekly meeting goal:** the "goal 2" on every chart and tile becomes your number.
- **Due:** which day after the week ends, and the time. Reports after it are marked late.
- **Questions:** time with Jesus, church on Sunday, Workflows, the leaders' meeting rating, and the
  free-text note. "Did you meet…?", who they met with, and who they're fighting for are always asked:
  they're the heart of Trellis.
- **Rating question:** what's being rated ("the most recent Leaders Meeting"), its short name on tiles,
  and the score at or below which Trellis asks why.
- **Anything else … should know:** who reads the notes (they appear under Comments & Headlines).

A hidden question stops counting toward a "complete" report, and its tiles hide too.

## Dashboards & stats

Choose which numbers appear on the front page, in each leader's **Weekly Statistics**, and on the
**Dashboard**.

![Dashboards and stats](img/20-settings-numbers.png)

For reference, here's what they look like with everything on:

![Front page numbers](img/05-home-numbers.png)

![A leader's Weekly Statistics](img/08-weekly-stats.png)

![The Dashboard](img/10-dashboard.png)

## Core Competencies

The discipleship topics leaders check off with the people they disciple. One topic per line; a line
starting with `##` starts a category. To link a topic to your materials, add `| link title | address`
after it, as many as you like:

```
## Foundations
The Gospel: Assurance of Salvation | Leader guide | https://drive.google.com/…
Identity in Christ
## Growth
Sharing Your Faith | Video | https://youtu.be/… | Handout | https://…
```

![Core Competencies](img/20-settings-competencies.png)

A topic's check-offs are kept by its name: renaming a topic starts it fresh. The total ("3/19") follows
your list.

## Staff

(With Staff development on.) The status words for staff (e.g. Career, Associate, Intern), when the Weekly
Staff Report is due, which of its questions are asked, the wording of the cohort and touch questions, and
whether profiles show Goals, Rocks and Assessments.

![Staff settings](img/20-settings-staff.png)

## Planning Center

The names of the group types, groups, events and workflows the nightly sync reads, and the note category
and field names Spiritual Milestones write to. See SETUP.md, step 9.

## Issue reports

Where **Report an issue** sends people: kept in Trellis (you read them here), or a link to your own form.

![Issue reports](img/20-settings-issues.png)

## Export & import: sharing a setup between ministries

**Download settings file** saves everything on this page as `trellis-settings.json`: words, features,
questions, competencies, Planning Center names. It never includes people, teams or notes. Another
ministry's admin loads it with **Load a settings file…**, then adjusts.

![Export and import](img/20-settings-share.png)

The file is plain JSON, only the settings that differ from `web/ministry.js`, for example:

```json
{
  "trellisSettings": 1,
  "settings": {
    "ministry": { "name": "Riverside Campus Ministry", "school": "State University" },
    "labels": { "Core Group Leader": "Small Group Leader", "Core Group": "Small Group" },
    "features": { "staff": true },
    "report": { "questions": { "church": false } }
  }
}
```

**Reset everything to defaults** goes back to `web/ministry.js`.

## Going further (for someone comfortable editing code)

- **Defaults:** `web/ministry.js` lists every setting with a comment. Changing a default there changes it
  for any setting no admin has changed.
- **Where a setting is used:** in `web/index.html`, `on("features.staff")`, `on("report.questions.church")`
  and the like decide what's drawn; `CFG` holds the merged settings. To make something new switchable, add
  its default to `ministry.js`, wrap its drawing in `on("…")`, and add a checkbox in
  `settingsTabHtml()` (search for `fChecks(`).
- **A brand-new question** needs a database column (a new file in `supabase/migrations/`), a line in
  `web/db.js` (`saveReports` and `load`), and the question in `weeklyReportHtml()`.
- **The nightly sync** reads `ministry_settings` too (`supabase/functions/pco-sync/index.ts`,
  `loadSettings()`), so Planning Center names never need a code change.
- **Security rules** live in the database. After changing anything about who sees what, run
  `supabase/tests/rls_check.sql`.
