// Step 55, Decision 138: the owner morning summary, the app-side wiring.
//   the Settings toggle's label and help, the saved message, the Templates entry
// Run: node --test test/morning-summary.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { templateEntry, templateLabel, whenLine, isEditableTemplate } from "../lib/templates.mjs";

const read = (f) => readFileSync(new URL(`../${f}`, import.meta.url), "utf8");

test("Templates: owner_daily_check is the Morning summary, every morning at 7:00", () => {
  const e = templateEntry("owner_daily_check");
  assert.ok(e, "owner_daily_check is listed");
  assert.equal(templateLabel("owner_daily_check"), "Morning summary");
  assert.equal(e.audience, "Staff");
  assert.equal(e.when, "Every morning at 7:00");
  assert.equal(whenLine(e.when), "Every morning at 7:00");
  assert.equal(isEditableTemplate("owner_daily_check"), true);
});

test("Settings: the toggle says morning summary, with the 7:00 help line", () => {
  const src = read("app/staff/settings/daily-check.tsx");
  assert.match(src, /Email me the morning summary/);
  assert.match(src, /Every morning at 7:00, today&apos;s classes and anything that needs your attention\./);
  assert.doesNotMatch(src, /daily money check/i);
});

test("Settings: the saved message names the morning summary both ways", () => {
  const src = read("app/staff/settings/actions.ts");
  assert.match(src, /The owner gets the morning summary at 7:00 each morning\./);
  assert.match(src, /Morning summary email turned off\./);
});

test("No em dash in the new copy", () => {
  for (const f of ["app/staff/settings/daily-check.tsx", "lib/templates.mjs"]) {
    const line = read(f).split("\n").filter((l) => /morning summary|Morning summary|Every morning at 7:00/.test(l));
    for (const l of line) assert.ok(!l.includes("—"), `${f}: ${l}`);
  }
});
