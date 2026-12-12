// Decision 42 (c) and 123 (c), Step 50: the popup card's words and wiring, and
// the live-check warm-up. The database behaviour is test/class_type_change_test.sql.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { typeConfirmLine, uncoveredLine, typeChangedLine, canChangeType } from "../lib/class-type-change.mjs";
import { pushContent } from "../lib/push.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

test("the confirmation line counts the bookings and names the new type", () => {
  assert.equal(typeConfirmLine(2, "Reformer Burn"), "2 booked. They will get a short note that the class is now Reformer Burn.");
  assert.equal(typeConfirmLine("3", "Flow"), "3 booked. They will get a short note that the class is now Flow.");
});

test("42 (c) 3: members whose plan would not cover the new type are named; none gives no line", () => {
  assert.equal(uncoveredLine([], "Burn"), null);
  assert.equal(uncoveredLine(null, "Burn"), null);
  assert.equal(uncoveredLine(["Mia Flowonly"], "Burn"), "Mia Flowonly: their plan does not cover Burn. Their booking is kept.");
  assert.equal(uncoveredLine(["A B", "C D", "E F"], "Burn"), "A B, C D and E F: their plans do not cover Burn. Their bookings are kept.");
});

test("the after line says how many were told", () => {
  assert.equal(typeChangedLine("Burn", 0), "This class is now Burn.");
  assert.equal(typeChangedLine("Burn", 1), "This class is now Burn. 1 booked member was told.");
  assert.equal(typeChangedLine("Burn", 2), "This class is now Burn. 2 booked members were told.");
});

test("no em dash in any line", () => {
  for (const s of [typeConfirmLine(1, "X"), uncoveredLine(["A", "B"], "X"), typeChangedLine("X", 2)]) {
    assert.ok(!s.includes("—"), s);
  }
});

test("the card shows only for a class that has not started and is not cancelled or private", () => {
  const now = 1_000_000;
  assert.equal(canChangeType({ startsAtMs: now + 1 }, now), true);
  assert.equal(canChangeType({ startsAtMs: now }, now), false);
  assert.equal(canChangeType({ startsAtMs: now - 1 }, now), false);
  assert.equal(canChangeType({ startsAtMs: now + 1, cancelled: true }, now), false);
  assert.equal(canChangeType({ startsAtMs: now + 1, isPrivate: true }, now), false);
  assert.equal(canChangeType({}, now), false);
});

test("the popup renders the card for managers under canChangeType", () => {
  const p = read("components/schedule/block-panel.tsx");
  assert.match(p, /import ClassTypeCard from "@\/components\/schedule\/class-type"/);
  // Decision 126 (c): the card takes its list of types from the popup's one read.
  assert.match(p, /canManage && canChangeType\(\{ cancelled: facts\.cancelled, isPrivate: facts\.isPrivate, startsAtMs: facts\.startsAtMs \}\) && \(\s*loaded \? <ClassTypeCard occurrenceId=\{facts\.id\} types=\{loaded\.classType\} \/>/);
});

test("the card asks first, lists the uncovered names, and confirms with p_confirmed", () => {
  const c = read("components/schedule/class-type.tsx");
  assert.match(c, /Change class type for this class only/);
  assert.match(c, /changeClassType\(occurrenceId, pick, confirmed\)/);
  assert.match(c, /uncoveredLine\(ask\.uncovered, ask\.className\)/);
  assert.match(c, /onClick=\{\(\) => go\(true\)\}/);
  // Decision 126 (c): one refresh, not two. The action's revalidatePath brings
  // the fresh classes back with its answer; the card asks for no second render.
  assert.doesNotMatch(c, /router\.refresh\(\)/);
  const a = read("app/staff/schedule/type-actions.ts");
  assert.match(a, /^"use server";/);
  assert.match(a, /if \(r\.changed\) \{\s*revalidatePath\("\/schedule"\);/);
  assert.match(a, /rpc\("change_occurrence_type", \{\s*p_occurrence_id: occurrenceId, p_class_type_id: classTypeId, p_confirmed: confirmed,/);
  assert.match(a, /\.eq\("status", "active"\)/);
  assert.match(a, /\.eq\("session_kind"/);
});

test("the push for a changed type is its own sentence and opens the class", () => {
  const origin = "https://reformcollective.studiior.app";
  const occ = "11111111-2222-3333-4444-555555555555";
  const r = pushContent({ template: "class_type_changed", subject: "x",
    links: { occurrence_id: occ, manage_link: `${origin}/class/${occ}`, push_body: "Your 7:00 AM class on Tuesday 8 December is now Reformer Burn." } }, origin);
  assert.equal(r.title, "Class updated");
  assert.equal(r.body, "Your 7:00 AM class on Tuesday 8 December is now Reformer Burn.");
  assert.equal(r.url, `${origin}/class/${occ}`);
});

test("123 (c): the live check warms up once per host, untimed, before the timed loop", () => {
  const s = read("scripts/live-check.sh");
  const warmDb = s.indexOf('supabase db query --linked "select 1;" >/dev/null 2>&1 || true');
  const warmHttp = s.search(/curl -s -o \/dev\/null -X POST "https:\/\/\$REF\.supabase\.co\/rest\/v1\/rpc\/public_schedule"[^\n]*\\\n[^\n]*\\\n[^\n]*\|\| true/);
  const loop = s.indexOf("for i in 1 2; do");
  assert.ok(warmDb > 0 && warmHttp > warmDb && loop > warmHttp, "warm-up sits before the first timed round");
  assert.match(s, /SERVER_LIMIT_MS="1000"/);
  assert.match(s, /WALL_LIMIT_S="2\.5"/);
  // Every timed round still clears the cache itself.
  assert.match(s.slice(loop), /delete from public_schedule_cache where slug = '\$SLUG';/);
  assert.match(s.slice(loop), /clear_cache\n/);
});
