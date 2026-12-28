#!/usr/bin/env node
"use strict";

const fs = require("fs");
const path = require("path");
const vm = require("vm");

const root = path.resolve(__dirname, "..");
const helpersPath = path.join(root, "google-apps-script", "Helpers.js");
const codePath = path.join(root, "google-apps-script", "Code.js");

const TESTING_ID =
  "c_5cb05bbb3866e1eb4c212e1e62443d37ca89d0645720f4e05b2668f7d9105e05@group.calendar.google.com";
const PUBLIC_ID =
  "09207310ecebf3ee0e02d94bb6b8c6acadfd9af40f968f7f3b153f7c7629d455@group.calendar.google.com";

let failures = 0;

function check(condition, message) {
  if (!condition) {
    console.error("FAIL: " + message);
    failures += 1;
  }
}

// Apps Script Utilities.formatDate uses Java SimpleDateFormat. YYYY is the
// week-year (US weeks start on Sunday), so 31 December 2026 is week-year 2027.
function appsScriptWeekYear(date) {
  const dayStart = Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate());
  const weekStart = dayStart - date.getUTCDay() * 86400000;
  const weekEnd = weekStart + 6 * 86400000;
  const jan1Next = Date.UTC(date.getUTCFullYear() + 1, 0, 1);
  if (weekStart <= jan1Next && jan1Next <= weekEnd) return date.getUTCFullYear() + 1;
  return date.getUTCFullYear();
}

function formatLikeAppsScript(date, _timeZone, format) {
  const value = new Date(date);
  const pad = (n) => String(n).padStart(2, "0");
  let out = format
    .replace(/YYYY/g, String(appsScriptWeekYear(value)))
    .replace(/yyyy/g, String(value.getUTCFullYear()))
    .replace(/MM/g, pad(value.getUTCMonth() + 1))
    .replace(/dd/g, pad(value.getUTCDate()))
    .replace(/HH/g, pad(value.getUTCHours()))
    .replace(/mm/g, pad(value.getUTCMinutes()))
    .replace(/ss/g, pad(value.getUTCSeconds()));
  return out.replace(/'([^']*)'/g, "$1");
}

function rruleComponent(ical) {
  return {
    getAllProperties(name) {
      if (name === "rrule") return [{ toICALString: () => ical }];
      return [];
    },
  };
}

function loadSyncScript(calendarListGet) {
  const logs = [];
  const context = {
    Utilities: {
      formatDate: formatLikeAppsScript,
    },
    Logger: {
      log(message) {
        logs.push(String(message));
      },
    },
    Calendar: {
      CalendarList: {
        get: calendarListGet,
      },
      Calendars: {
        insert() {
          throw new Error("sync must not create calendars");
        },
      },
      newCalendar() {
        throw new Error("sync must not create calendars");
      },
    },
    defaultMaxRetries: 0,
    console,
  };
  vm.createContext(context);
  vm.runInContext(fs.readFileSync(helpersPath, "utf8"), context);
  vm.runInContext(fs.readFileSync(codePath, "utf8"), context);
  context.logs = logs;
  return context;
}

const code = fs.readFileSync(codePath, "utf8");
const helpers = fs.readFileSync(helpersPath, "utf8");

check(code.includes(TESTING_ID), "testing calendar mapping uses the calendar ID");
check(code.includes('"BotC Events UK (sync testing)"'), "testing calendar mapping keeps the nickname");
check(code.includes(PUBLIC_ID), "public calendar mapping uses the calendar ID");
check(code.includes('"BOTC in-person Events UK"'), "public calendar mapping keeps the nickname");
check(
  /^\s*\["https:\/\/botc-events\.uk\/calendar\/events\.ics", "09207310ecebf3ee0e02d94bb6b8c6acadfd9af40f968f7f3b153f7c7629d455@group\.calendar\.google\.com", "BOTC in-person Events UK"\],?\s*$/m.test(
    code
  ),
  "public calendar mapping is enabled"
);
check(!helpers.includes("CalendarList.list"), "calendar lookup no longer searches by name");
check(!helpers.includes("Calendars.insert"), "missing calendars are not created");

const loaded = loadSyncScript(function (calendarId) {
  return {
    id: calendarId,
    accessRole: "writer",
  };
});

check(Array.isArray(loaded.sourceCalendars), "sourceCalendars is defined");
check(loaded.sourceCalendars.length === 2, "testing and public calendars are both enabled");
check(loaded.sourceCalendars[0][1] === TESTING_ID, "first mapping targets the testing calendar ID");
check(
  loaded.sourceCalendars[0][2] === "BotC Events UK (sync testing)",
  "first mapping keeps the testing calendar nickname"
);
check(loaded.sourceCalendars[1][1] === PUBLIC_ID, "second mapping targets the public calendar ID");
check(
  loaded.sourceCalendars[1][2] === "BOTC in-person Events UK",
  "second mapping keeps the public calendar nickname"
);

const condensed = loaded.condenseSourceCalendars([
  ["https://example.test/a.ics", TESTING_ID, "Testing"],
  ["https://example.test/b.ics", TESTING_ID, "Testing"],
  ["https://example.test/c.ics", PUBLIC_ID, "Public"],
]);
check(condensed.length === 2, "sources that share a calendar ID are condensed together");
check(condensed[0][0] === TESTING_ID, "condensed mapping keeps the calendar ID");
check(condensed[0][1].length === 2, "condensed mapping keeps both ICS sources");
check(condensed[0][2] === "Testing", "condensed mapping keeps the nickname");
check(condensed[1][0] === PUBLIC_ID, "a second calendar ID stays a separate mapping");

const writable = loaded.setupTargetCalendar(TESTING_ID, "BotC Events UK (sync testing)");
check(writable && writable.id === TESTING_ID, "writable calendar IDs are accepted");

const reader = loadSyncScript(function (calendarId) {
  return {
    id: calendarId,
    accessRole: "reader",
  };
});
check(
  reader.setupTargetCalendar(TESTING_ID, "BotC Events UK (sync testing)") == null,
  "read-only calendars are skipped"
);
check(
  reader.logs.some((line) => line.includes("No write access")),
  "read-only calendars log a write-access error"
);

const missing = loadSyncScript(function () {
  throw new Error("Not Found");
});
check(
  missing.setupTargetCalendar(PUBLIC_ID, "BOTC in-person Events UK") == null,
  "unknown calendar IDs are skipped"
);
check(
  missing.logs.some((line) => line.includes("Cannot access calendar")),
  "unknown calendar IDs log an access error"
);

const cleanupUntil = loaded.parseRecurrenceRule(
  rruleComponent("RRULE:FREQ=WEEKLY;UNTIL=20261231T211500;BYDAY=FR"),
  0
);
check(cleanupUntil.length === 1, "a recurrence rule is returned");
check(
  cleanupUntil[0] === "RRULE:FREQ=WEEKLY;UNTIL=20261231T211500Z;BYDAY=FR",
  "31 December 2026 UNTIL stays in 2026"
);

const midYearUntil = loaded.parseRecurrenceRule(
  rruleComponent("RRULE:FREQ=WEEKLY;BYDAY=TU;UNTIL=20260811T220000"),
  0
);
check(
  midYearUntil[0] === "RRULE:FREQ=WEEKLY;BYDAY=TU;UNTIL=20260811T220000Z",
  "a mid-year UNTIL keeps its calendar year"
);

const openEnded = loaded.parseRecurrenceRule(
  rruleComponent("RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=FR"),
  0
);
check(
  openEnded[0] === "RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=FR",
  "a rule without UNTIL is left unchanged"
);

const siteConfig = fs.readFileSync(path.join(root, "_config.yml"), "utf8");
check(
  siteConfig.includes('calendar_id: "' + PUBLIC_ID + '"'),
  "the site subscribes visitors to the public calendar"
);

if (failures > 0) {
  console.error(failures + " check(s) failed");
  process.exit(1);
}

console.log("google calendar sync checks passed");
