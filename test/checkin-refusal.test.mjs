// Step 40: Decision 35 (d), a refused check-in leaves a trace.
// Runs with zero deps:  node --test test/checkin-refusal.test.mjs
//
//  - the sentences: desk and coach (not booked, window with the trigger's own
//    sentence, waiver, anything else), the member at the door (every reason,
//    the new waiver and window reasons, the fallback);
//  - a refusal is an answer: ok false, or no answer at all;
//  - the wiring: the desk button and the desk code read record_check_in's
//    answer (the bug that hid Mari's refusals), the coach button and scan read
//    it, the member check-in maps through selfRefusal.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  staffRefusal, selfRefusal, refused, NOT_BOOKED, NOT_RECORDED, WAIVER, SELF_SENTENCES, SELF_FALLBACK,
} from "../lib/checkin-refusal.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

test("desk and coach sentences, the same words the coach button showed", () => {
  assert.equal(NOT_BOOKED, "They aren't booked into this class.");
  assert.equal(NOT_RECORDED, "That could not be recorded.");
  assert.equal(staffRefusal({ ok: false, reason: "not_booked" }), NOT_BOOKED);
  assert.equal(staffRefusal({ ok: false, reason: "waiver" }), WAIVER);
  assert.equal(staffRefusal({ ok: false, reason: "waiver" }, "Mari"), "Mari needs to sign the studio waiver first.");
  const msg = "check-in closed 15 minutes after the class ended (class ended 2026-12-05 08:50:00+00)";
  assert.equal(staffRefusal({ ok: false, reason: "window", message: msg }), msg, "the trigger's own sentence, as before");
  assert.equal(staffRefusal({ ok: false, reason: "window" }), NOT_RECORDED);
  assert.equal(staffRefusal({ ok: false, reason: "not_found" }), NOT_RECORDED);
  assert.equal(staffRefusal(null), NOT_RECORDED);
});

test("the member at the door: every reason has its sentence", () => {
  for (const r of ["not_found", "not_booked", "class_not_scheduled", "month_not_published", "window_closed",
                   "no_location", "too_far", "low_accuracy", "studio_has_no_location", "waiver", "window"]) {
    assert.equal(selfRefusal({ ok: false, reason: r }), SELF_SENTENCES[r], r);
  }
  assert.equal(selfRefusal({ ok: false, reason: "waiver" }), "Please sign the studio waiver in the app before checking in.",
    "the same words the PT422 used to show");
  assert.equal(selfRefusal({ ok: false, reason: "window" }), SELF_SENTENCES.window_closed);
  assert.equal(selfRefusal({ ok: false, reason: "mystery" }), SELF_FALLBACK);
});

test("a refusal is an answer", () => {
  assert.equal(refused({ ok: false, reason: "not_booked" }), true);
  assert.equal(refused(null), true);
  assert.equal(refused({ ok: true }), false);
  assert.equal(refused({ ok: true, already: true }), false);
});

test("the wiring", () => {
  const staff = read("app/staff/actions.ts");
  const desk = staff.slice(staff.indexOf("export async function checkIn("));
  assert.ok(desk.indexOf("const { data, error } = await supabase.rpc(\"record_check_in\"") > 0, "the desk reads the answer");
  assert.ok(desk.includes("if (!error && refused(data as CheckInAnswer)) return staffRefusal(data as CheckInAnswer);"),
    "the desk shows the refusal instead of reporting success");
  assert.ok(staff.includes("if (refused(ci)) return { ok: false, message: staffRefusal(ci, row.first_name) };"), "the desk code");
  const coach = read("app/member/instructor/actions.ts");
  assert.ok(coach.includes("if (refused(res)) return { error: staffRefusal(res) };"), "the coach button");
  assert.ok(coach.includes("if (refused(r)) return { error: staffRefusal(r, m.first_name) };"), "the coach scan");
  const member = read("app/member/actions.ts");
  assert.ok(member.includes("if (!r.ok) return { ok: false, message: selfRefusal(r) };"), "the member at the door");
  assert.ok(!member.includes("SELF_CHECKIN_REASONS"), "one list of sentences");
  const mig = read("supabase/migrations/20260834070000_decision35d_checkin_trace.sql");
  assert.ok(mig.includes("'checkin.refused'"));
  assert.ok(mig.includes("when sqlstate 'PT422' then"), "the trigger refusals are caught, so the row survives");
});
