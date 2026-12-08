// Your ministry's settings for Trellis.
//
// Everything here is a DEFAULT. An admin can change any of it later in the app (Settings, while Edit
// is on); what they save there is kept in the database (public.ministry_settings) and wins over this
// file. So: set the basics here once when you set Trellis up, then use the Settings page.
//
// Nothing in this file is secret. It ships to every browser.
(function () {
  "use strict";

  var DEFAULTS = {
    // ---------- who you are ----------
    ministry: {
      name: "Your Ministry",                  // e.g. "Riverside Campus Ministry"
      tagline: "",                            // shown on the sign-in page, e.g. "Love God. Love people."
      appName: "Trellis",                     // the name in the header and browser tab
      subtitle: "Framework for Fruitful Discipleship",
      logoUrl: "",                            // a PNG or SVG in web/ (e.g. "/logo.png") or blank for none
      school: "",                             // e.g. "State University"; used in "State University break"
      supportName: "your Trellis admins",     // who people should ask for help
      helpUrl: "/help/"
    },

    // ---------- colours (blank = Trellis green and gold) ----------
    theme: { accent: "", accentDeep: "", gold: "" },

    // ---------- your words for things ----------
    // Trellis is written with these terms. Map any of them to the words your ministry uses, e.g.
    //   "Core Group Leader": "Small Group Leader", "Core Group": "Small Group", "CGL": "SGL",
    //   "Resource Team": "Coaching Team", "RTL": "Coach"
    // Longer phrases win over shorter ones, and lowercase forms are handled for you.
    labels: {},

    // ---------- calendar ----------
    timezone: "America/New_York",
    schoolYear: { startMonth: 7 },            // 7 = school years run July 1 - June 30
    breaks: { label: "break" },               // "<school> break" on the pause banner

    // ---------- leaders discipled directly by staff ----------
    // Teams (by their id, shown in the address bar as ?team=...) that aren't Resource Teams: one staff
    // member discipling a few Core Group Leaders. They get their own heading on the front page.
    directTeams: [],
    directHeading: "Staff Core Group Leaders",

    // ---------- goals ----------
    goals: { meetingsPerWeek: 2 },           // discipleship meetings a Core Group Leader aims for each week

    // ---------- the weekly report ----------
    report: {
      dueDays: 10,          // days after the week's Sunday: 10 = the Wednesday after the week ends
      dueHour: 17,          // 5 pm
      questions: {
        jesus: true,        // "Times ... intentionally spent time with Jesus in the last 7 days"
        church: true,       // "Did ... attend church this past Sunday?"
        workflows: true,    // Planning Center Workflow cards moved forward (needs Planning Center)
        rating: true,       // rating of your leaders' meeting, 1-10
        note: true          // "Anything else ... should know"
      },
      ratingEvent: "the most recent leaders’ meeting",
      ratingShort: "Leaders’ meeting rating",
      lowRating: 7,         // a rating this low or lower asks "why?"
      noteAudience: "the leadership team",
      churchFrom: ""        // optional: first week (a Sunday, YYYY-MM-DD) the church question was asked
    },

    // ---------- what shows where ----------
    // Turn whole parts of Trellis on or off. Anything off is hidden for everyone.
    features: {
      planningCenter: true,     // Core Group rosters, attendance and visitors from Planning Center
      workflows: true,          // Planning Center Workflow cards on the weekly report
      newProfiles: true,        // conversion and retention rates (admins, front page)
      leaderMeetings: true,     // attendance at leaders' meetings (from Planning Center)
      milestones: false,        // Spiritual Milestones (salvations, baptisms, healings)
      staff: false,             // Staff development: Weekly Staff Report, profiles, goals, assessments
      staffTeamMap: true,       // (with staff) the Staff Team Map of everyone's assessments
      comments: true,           // Comments & Headlines page
      dashboard: true,          // Dashboard page
      search: true,             // the search bar for admins, staff and Resource Team Leaders
      issueReports: true        // "Report an issue" in the footer
    },
    // Front page numbers (admins and Resource Team Leaders)
    home: {
      conversion: true, retention: true, cgls: true, discipling: true, fighting: true,
      leaderMeetings: true, studentMeetings: true, bibleStudy: true, trends: true
    },
    // A Core Group Leader's "Weekly Statistics" tiles
    stats: {
      pattern: true, avg: true, last: true, half: true, zeros: true, ones: true,
      disc: true, fight: true, sunday: true, church: true, jesus: true, rate: true,
      meetingsChart: true, fightingChart: true
    },
    // The Dashboard
    dashboard: {
      attention: true, tiles: true, charts: true, table: true, visitors: true, milestones: true
    },

    // ---------- Staff development (when features.staff is on) ----------
    staff: {
      statuses: ["Career", "Associate", "Intern"],
      dueDays: 1, dueHour: 17,   // Weekly Staff Report: due Monday 5 pm after the week it covers
      questions: { cohort: true, touch: true, sabbath: true, church: true, jesus: true, avail: true, rating: true },
      cohortQuestion: "Do you have a staff cohort event on the calendar in the next 30 days?",
      touchQuestion: "Have you made at least 1 touch with a non-Core Group Leader in the last 7 days?",
      goals: true, rocks: true, assessments: true
    },

    // ---------- Core Competencies: the discipleship topics ----------
    // Each item can link to your materials: { name: "...", links: [{ t: "Leader guide", u: "https://..." }] }
    competencies: [
      { category: "Foundations", items: [
        { name: "The Gospel: Assurance of Salvation" }, { name: "Identity in Christ" }, { name: "Spiritual Habits" },
        { name: "Scriptures" }, { name: "Water Baptism" }, { name: "Baptism in the Holy Spirit" },
        { name: "Living a Holy Life" }, { name: "Biblical Community" }
      ] },
      { category: "Growth", items: [
        { name: "Forgiveness" }, { name: "Wisdom: Hearing God’s Voice" }, { name: "Serving Others" },
        { name: "Sharing Your Faith" }, { name: "Making Disciples" }, { name: "Healthy Relationships" },
        { name: "Lordship: Time, Money, and Giftings" }
      ] },
      { category: "Sending", items: [
        { name: "Calling and Vocation" }, { name: "Marketplace Mission" },
        { name: "Finding and Investing in the Local Church" }, { name: "Life After College" }
      ] }
    ],

    // ---------- Planning Center (read by the nightly sync too) ----------
    // Names exactly as they appear in Planning Center. Leave one blank to skip that part of the sync.
    pco: {
      coreGroupType: "Core Groups",            // Groups → group type holding every Core Group
      resourceGroupType: "Resource Teams",     // group type of your Resource Teams (for their meetings)
      resourceEvents: ["Resource Team Meeting"],
      leaderGroup: "Core Group Leaders",       // one group every leader belongs to (for all-leader meetings)
      leaderEvents: ["Leaders Meeting"],
      workflows: ["New Contact", "Inactive Members"],   // People → Workflows shown on the weekly report
      milestoneNoteCategory: "Spiritual Milestones",
      waterBaptismField: "baptized_in_water",           // field slugs on a "Spiritual Milestones" tab
      spiritBaptismField: "baptized_in_the_holy_spirit"
    },

    // Where "Report an issue" goes: blank keeps reports in Trellis (admins read them in Settings);
    // or a link to your own form, e.g. a Google Form.
    issueUrl: ""
  };

  function isObj(x) { return x && typeof x === "object" && !Array.isArray(x); }
  function merge(base, over) {
    var out = {};
    Object.keys(base).forEach(function (k) { out[k] = base[k]; });
    if (!isObj(over)) return out;
    Object.keys(over).forEach(function (k) {
      out[k] = isObj(base[k]) && isObj(over[k]) ? merge(base[k], over[k]) : over[k];
    });
    return out;
  }
  function clone(x) { return JSON.parse(JSON.stringify(x)); }

  // ---------- labels: swap Trellis's words for yours, everywhere on the page ----------
  var labelRe = null, labelMap = {};
  function cap(s) { return s.charAt(0).toUpperCase() + s.slice(1); }
  function setLabels(labels) {
    labelMap = {};
    Object.keys(labels || {}).forEach(function (from) {
      var to = String(labels[from] || "").trim();
      from = String(from).trim();
      if (!from || !to || from === to) return;
      if (from !== from.toUpperCase()) {   // not an abbreviation: add lowercase and Capitalized forms
        var keepCase = to === to.toUpperCase();   // "SGL" stays "SGL"
        labelMap[from.toLowerCase()] = keepCase ? to : to.toLowerCase();
        labelMap[cap(from.toLowerCase())] = keepCase ? to : cap(to.toLowerCase());
        var title = function (x) { return x.replace(/\b[a-z]/g, function (c) { return c.toUpperCase(); }); };
        labelMap[title(from.toLowerCase())] = keepCase ? to : title(to.toLowerCase());
      }
      labelMap[from] = to;
    });
    var keys = Object.keys(labelMap).sort(function (a, b) { return b.length - a.length; });
    labelRe = keys.length ? new RegExp("\\b(" + keys.map(function (k) { return k.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"); }).join("|") + ")(s?)(?![a-z])", "g") : null;
  }
  function plural(w) { return /(s|sh|ch|x|z)$/i.test(w) ? w + "es" : /[^aeiou]y$/i.test(w) ? w.slice(0, -1) + "ies" : w + "s"; }
  function relabelText(s) {
    return labelRe && s ? s.replace(labelRe, function (m, word, pl) { var to = labelMap[word] || word; return pl ? (to === word ? word + pl : plural(to)) : to; }) : s;
  }
  var SKIP = { SCRIPT: 1, STYLE: 1, TEXTAREA: 1, INPUT: 1, SELECT: 0, OPTION: 0 };
  function relabel(root) {
    if (!labelRe || !root) return;
    if (root.nodeType === 3) {
      var p = root.parentNode;
      if (p && (SKIP[p.nodeName] || (p.closest && p.closest("[data-norelabel]")))) return;
      var t = relabelText(root.nodeValue);
      if (t !== root.nodeValue) root.nodeValue = t;
      return;
    }
    if (root.nodeType !== 1 || SKIP[root.nodeName] || (root.hasAttribute && root.hasAttribute("data-norelabel"))) return;
    ["placeholder", "title", "aria-label", "label"].forEach(function (a) {
      if (root.hasAttribute(a)) { var v = root.getAttribute(a), n = relabelText(v); if (n !== v) root.setAttribute(a, n); }
    });
    for (var c = root.firstChild; c; c = c.nextSibling) relabel(c);
  }
  var observer = null;
  function watch() {
    if (observer || !window.MutationObserver) return;
    observer = new MutationObserver(function (muts) {
      if (!labelRe) return;
      muts.forEach(function (m) {
        if (m.type === "characterData") relabel(m.target);
        else if (m.type === "attributes") relabel(m.target);
        else m.addedNodes.forEach(relabel);
      });
    });
    observer.observe(document.body, { subtree: true, childList: true, characterData: true, attributes: true, attributeFilter: ["placeholder", "title", "aria-label"] });
    relabel(document.body);
    document.title = relabelText(document.title);
  }

  var current = clone(DEFAULTS);
  window.TrellisMinistry = {
    defaults: function () { return clone(DEFAULTS); },
    // the settings in force: this file's defaults with the database's saved overrides on top
    apply: function (saved) {
      current = merge(clone(DEFAULTS), saved || {});
      setLabels(current.labels);
      if (document.body) { watch(); relabel(document.body); }
      return current;
    },
    get: function () { return current; },
    on: function (path) {
      var v = current;
      String(path).split(".").forEach(function (k) { v = v == null ? undefined : v[k]; });
      return v !== false && v != null;
    },
    relabelText: relabelText,
    merge: merge
  };
  setLabels(current.labels);
})();
