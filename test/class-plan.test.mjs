// Decision 147: the words of the class plan, and that Hide never claims a saving.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { moveTitle, moveReason, moveScope, moveTells, planDone, slotLine, comingLine, hideCoreNote, coreCostNote } from "../lib/class-plan.mjs";
import { promoteOnly, ruleSentence } from "../lib/demand.mjs";

const peso = (c) => `₱${Math.round(c / 100).toLocaleString("en-US")}`;
const a = { dow: 7, hr: 16, type_key: "S", type_name: "REFORMER SCULPT", n_weeks: 4, empty_weeks: 3, booked: 1, free_seats: 0 };
const b = { dow: 2, hr: 11, type_key: "S", type_name: "REFORMER SCULPT", n_weeks: 4, empty_weeks: 1, booked: 5, free_seats: 2 };
const swap = { rank: 1, kind: "swap", key: "k", gain_cents: 51100, a, b, first: "2026-12-21", last: "2027-01-25", count: 3, dates: ["2026-12-21", "2027-01-04", "2027-01-25"] };

test("a swap names both slots, the weeks behind it and the fee", () => {
  assert.equal(moveTitle(swap), "Make Sunday 4 PM Reformer Sculpt flex, and Tuesday 11 AM Reformer Sculpt core");
  assert.equal(moveReason(swap, { money: peso, holding: 40000 }),
    "Sunday 4 PM Reformer Sculpt had bookings in 1 of the last 4 weeks (1 booking). Tuesday 11 AM Reformer Sculpt had bookings in 3 of the last 4 weeks (5 bookings, 2 of the seats used free). An empty core class still pays the coach ₱400; an empty flex class pays nothing.");
  assert.match(moveTells(swap), /so are both coaches/);
});
test("the picked date narrows the weeks, and the week stays the same size", () => {
  assert.equal(moveScope(swap), "Changes 3 weeks, 21 Dec to 25 Jan. The number of classes and core classes a week stays the same.");
  assert.equal(moveScope(swap, "2027-01-05"), "Changes 1 week, 25 Jan. The number of classes and core classes a week stays the same.");
  assert.equal(moveScope(swap, "2027-02-01"), "No classes to change after that date.");
});
test("a move and a type change", () => {
  const w = { dow: 5, hr: 17, type_name: "REFORMER FLOW", window_ran: 3, window_seats: 9 };
  assert.equal(moveTitle({ kind: "move", a, b: w }), "Move Sunday 4 PM Reformer Sculpt to Friday 5 PM");
  assert.equal(moveTitle({ kind: "type", a, b: w }), "Change Sunday 4 PM Reformer Sculpt to Reformer Flow");
  assert.match(moveReason({ kind: "move", a, b: w }), /3 classes ran there in that time with 9 seats used/);
});
test("the other lines", () => {
  assert.equal(planDone({ ...swap, at: "x", who: "Deanna" }), "Made Sunday 4 PM Reformer Sculpt flex, and Tuesday 11 AM Reformer Sculpt core, 3 weeks from 21 Dec, Deanna");
  assert.equal(slotLine({ costed: 4, ran: 3, sched: 4, seats: 8, free_seats: 8, new_people: 8 }), "3 of 4 ran, 8 seats, 8 free, brings new people: 8");
  assert.equal(slotLine({ costed: 0, sched: 4 }), "4 scheduled, none ran");
  assert.match(comingLine([{ week: "a", classes: 110, core: 11 }, { week: "b", classes: 108, core: 11 }]), /about 108 classes, 11 of them core/);
  assert.equal(comingLine([]), null);
});
test("Hide never claims to save a holding fee, anywhere", () => {
  assert.equal(hideCoreNote(peso, 40000), "Hiding only takes the class off the member side. It is still core, so if nobody comes the coach is still paid the ₱400 holding fee.");
  const s = ruleSentence("consolidate", { n_weeks: 4, holding_week_cents: 40000 }, { money: peso });
  assert.ok(!/Saves the/.test(s) && /does not save/.test(s));
  for (const f of ["lib/demand.mjs", "app/staff/schedule/demand-board.tsx", "app/staff/retention/demand-list.tsx", "components/schedule/visibility.tsx", "components/schedule/block-panel.tsx"])
    assert.ok(!/[Ss]aves? (the|a|\$\{[^}]*\}) ?[^.\n]*holding fee/.test(readFileSync(f, "utf8").replace(/Hiding does not save the[^`]*`/g, "").replace(/\/\/ Decision 147 \(b\)[^\n]*/g, "")), f);
  assert.ok(readFileSync("app/staff/schedule/demand-board.tsx", "utf8").includes("hideCoreNote(money, holdingFee)"));
});
test("setting a class to core says its cost first", () => {
  assert.equal(coreCostNote(peso, 40000), "As core it costs ₱400 even if nobody comes.");
  assert.ok(readFileSync("components/schedule/block-panel.tsx", "utf8").includes('data-testid="core-cost"'));
});
test("only Promote is suggested on the Demand screens; every slot stays", () => {
  const l = promoteOnly({ slots: [{ rule: "consolidate" }, { rule: "promote" }, { rule: null }], actions: [{ rule: "flex_it" }, { rule: "promote" }, { rule: "make_core" }] });
  assert.deepEqual(l.slots.map((s) => s.rule), [null, "promote", null]);
  assert.deepEqual(l.actions, [{ rule: "promote" }]);
  for (const f of ["app/staff/schedule/demand-view.tsx", "app/staff/retention/page.tsx"]) assert.ok(readFileSync(f, "utf8").includes("promoteOnly("), f);
});
test("nothing applies without a tap, and one path applies it", () => {
  const ui = readFileSync("app/staff/retention/class-plan.tsx", "utf8");
  assert.equal(ui.match(/applyPlanMove\(/g).length, 1);
  assert.ok(!ui.includes("useEffect"));
});
