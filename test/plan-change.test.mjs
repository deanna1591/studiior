// Decision 124: the plan-change words and the charging note arithmetic.
import { test } from "node:test";
import assert from "node:assert/strict";
import { chargeNote, freezeProblem, planChangeEligible, daysBetween, addDaysIso, shortDay, longDay,
  cancelledLine, endsAsAskedLine, switchLine, frozenLine, foundingLine, refusalSentence, REASON_CHIPS } from "../lib/plan-change.mjs";

test("the charging note matches the mockup example", () => {
  const n = chargeNote({ start: "2026-11-29", ret: "2027-01-04", renewsOn: "2026-12-25", price: "₱8,900", todayIso: "2026-11-28" });
  assert.equal(n.days, 36);
  assert.equal(n.paidLeft, 26);
  assert.equal(n.newRenewsOn, "2027-01-30");
  assert.deepEqual(n.lines, [
    "Nothing is charged while you're frozen.",
    "You have 26 paid days left. They pause on 29 Nov and pick up again on 4 Jan 2027.",
    "Your renewal moves from 25 Dec to 30 Jan 2027. You'll renew at ₱8,900 then.",
  ]);
});

test("one paid day is singular", () => {
  const n = chargeNote({ start: "2026-12-24", ret: "2026-12-31", renewsOn: "2026-12-25", price: "₱1", todayIso: "2026-12-01" });
  assert.match(n.lines[1], /You have 1 paid day left\./);
});

test("freeze limits: start window, return after start, max days, six months", () => {
  const base = { maxDays: 60, earliest: "2026-11-30", latest: "2026-12-13", nextAllowed: null };
  assert.equal(freezeProblem({ ...base, start: "2026-11-29", ret: "2026-12-10" }), "Pick a start date within the next 14 days.");
  assert.equal(freezeProblem({ ...base, start: "2026-12-14", ret: "2026-12-20" }), "Pick a start date within the next 14 days.");
  assert.equal(freezeProblem({ ...base, start: "2026-12-01", ret: "2026-12-01" }), "Pick a return date after the start.");
  assert.equal(freezeProblem({ ...base, start: "2026-12-01", ret: "2027-01-31" }), "A freeze can be up to 60 days.");
  assert.equal(freezeProblem({ ...base, start: "2026-12-01", ret: "2027-01-30" }), null);
  assert.equal(freezeProblem({ ...base, nextAllowed: "2027-03-01", start: "2026-12-01", ret: "2026-12-10" }), "You can freeze again from 1 Mar 2027.");
});

test("only a paid recurring membership is eligible", () => {
  const ok = { planType: "recurring", complimentary: false, privatePack: false, status: "active" };
  assert.equal(planChangeEligible(ok), true);
  assert.equal(planChangeEligible({ ...ok, status: "frozen" }), true);
  for (const t of ["drop_in", "class_pack", "trial", "group"]) assert.equal(planChangeEligible({ ...ok, planType: t }), false);
  assert.equal(planChangeEligible({ ...ok, complimentary: true }), false);
  assert.equal(planChangeEligible({ ...ok, privatePack: true }), false);
  assert.equal(planChangeEligible({ ...ok, status: "cancelled" }), false);
});

test("date helpers read a DATE as written", () => {
  assert.equal(daysBetween("2026-03-28", "2026-03-30"), 2); // across a clock change
  assert.equal(addDaysIso("2026-12-25", 36), "2027-01-30");
  assert.equal(shortDay("2027-01-04", "2026-11-30"), "4 Jan 2027");
  assert.equal(longDay("2027-01-04"), "Mon 4 Jan 2027");
});

test("the sentences, with no em dash anywhere", () => {
  const all = [cancelledLine("2026-12-25", "2026-11-30"), endsAsAskedLine("2026-12-25", "2026-11-30"),
    switchLine("2026-12-25", "Founding Unlimited", "2026-11-30"), frozenLine("2027-01-04"), foundingLine(20),
    refusalSentence("too_long"), refusalSentence("nope"), ...REASON_CHIPS];
  assert.equal(all[0], "Your plan stops on 25 Dec. Keep booking until then. You won't be asked to renew, and nothing else is charged.");
  assert.equal(all[1], "Ends 25 Dec, as you asked.");
  assert.equal(all[2], "Your new plan starts 25 Dec, when Founding Unlimited ends. You pay for it then.");
  assert.equal(all[3], "Frozen until Mon 4 Jan 2027. You can book classes from 4 Jan.");
  assert.equal(foundingLine(null), null);
  for (const s of all) assert.equal(s.includes("—"), false, s);
});
