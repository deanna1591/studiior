// Decision 139: a month opened for booking before coaches are assigned. The
// words are fixed in lib/open-early.mjs; every surface reads them from there
// (the embed is plain HTML and carries its own copy, checked here).
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { COACH_TBA, OPEN_EARLY_LABEL, OPEN_EARLY_HELP, OPEN_EARLY_STATE } from "../lib/open-early.mjs";
import { seedProps, SEED_KEYS } from "../lib/sheet-seed.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

test("the words are the ones Decision 139 fixed", () => {
  assert.equal(COACH_TBA, "Coach to be announced");
  assert.equal(OPEN_EARLY_LABEL, "Open for booking now, tell coaches later");
  assert.equal(OPEN_EARLY_HELP,
    "Assign coaches before each class's cut-off. A class with bookings and no coach is flagged in your morning summary 3 days ahead.");
  assert.equal(OPEN_EARLY_STATE, "Open for booking. Coaches not told yet.");
});

test("the Publish page has the tick, its help text and the state line", () => {
  const form = src("app/staff/publish/publish-form.tsx");
  assert.match(form, /name="open_early"/);
  assert.match(form, /OPEN_EARLY_LABEL/);
  assert.match(form, /OPEN_EARLY_HELP/);
  const actions = src("app/staff/publish/actions.ts");
  assert.match(actions, /p_open_early: openEarly/);
  const page = src("app/staff/publish/page.tsx");
  assert.match(page, /OPEN_EARLY_STATE/);
  assert.match(page, /coaches_pending/);
  assert.match(page, /Send this month&rsquo;s schedule to instructors/);
});

test("the Book card, class page and checkout say Coach to be announced", () => {
  const card = src("components/member/class-card.tsx");
  assert.match(card, /coachTba \? COACH_TBA : null/);
  // The studio's initials stand in for the coach photo.
  assert.match(card, /<Avatar name=\{coachTba\} url=\{null\}/);
  const page = src("components/member/class-detail-body.tsx");
  assert.match(page, /occ\.coach_tba_name/);
  assert.match(page, /\{COACH_TBA\}/);
  const checkout = src("app/member/checkout/[occurrenceId]/checkout-body.tsx");
  assert.match(checkout, /coachTba \? <p[^>]*>\{COACH_TBA\}<\/p>/);
  assert.match(src("app/member/book/page.tsx"), /coachTba: o\.coach_tba === true \? studioName : null/);
});

test("the class sheet seed carries the flag only when there is no coach", () => {
  assert.ok(SEED_KEYS.includes("coach_tba_name"));
  const base = { id: "a", name: "Flow", starts_at: "2027-01-02T01:00:00Z" };
  const tba = seedProps({ ...base, instructor: null, coach_tba_name: "RPC Pilates Studio" }, {});
  assert.equal(tba.occ.coach_tba_name, "RPC Pilates Studio");
  assert.equal(tba.occ.instructors, null);
  const named = seedProps({ ...base, instructor: "Migs", coach_tba_name: "RPC Pilates Studio" }, {});
  assert.equal(named.occ.coach_tba_name, null);
  const plain = seedProps({ ...base, instructor: null }, {});
  assert.equal(plain.occ.coach_tba_name, null);
});

test("the embed says the same words and keeps the studio initials", () => {
  const embed = src("embed/schedule-embed.html");
  assert.equal(embed.split(`"${COACH_TBA}"`).length - 1, 2);
  assert.match(embed, /else if \(c\.coach_tba\) sub\.push/);
  assert.match(embed, /else if \(c\.coach_tba\) meta\.push/);
  assert.match(embed, /initials\(studioName, 2\)/);
});
