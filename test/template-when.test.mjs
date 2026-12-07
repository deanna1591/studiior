// Decision 36 (b), Step 52: the class reminder's "when" line names the studio's
// own reminder hours on both Templates pages.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { whenLine, templateEntry } from "../lib/templates.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

test("the class reminder is 'Before a booked class' with the studio's hours", () => {
  const w = templateEntry("class_reminder").when;
  assert.equal(whenLine(w, { reminderHours: 12 }), "Before a booked class (12 hours before)");
  assert.equal(whenLine(w, { reminderHours: 1 }), "Before a booked class (1 hour before)");
  assert.equal(whenLine(w, { reminderHours: null }), "Before a booked class (12 hours before)");
  assert.ok(!/day before/i.test(w));
});

test("a when line with no token is unchanged", () => {
  assert.equal(whenLine("When the studio cancels a class they are booked into", { reminderHours: 3 }),
    "When the studio cancels a class they are booked into");
});

test("both Templates pages read reminder_hours_before and use whenLine", () => {
  for (const p of ["app/staff/settings/templates/page.tsx", "app/staff/settings/templates/[key]/page.tsx"]) {
    const s = read(p);
    assert.match(s, /reminder_hours_before/, p);
    assert.match(s, /whenLine\((k|e)\.when, \{ reminderHours: settings\?\.reminder_hours_before \}\)/, p);
  }
});
