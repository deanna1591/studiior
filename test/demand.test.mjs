// Step 46: Decision 137, timetable demand insights (Phase B).
// Runs with zero deps:  node --test test/demand.test.mjs
//
//  - the words, tints and strip lines of the Demand layer (lib/demand.mjs);
//  - the beacon fires after render and after the book_class answer, and is
//    never awaited;
//  - the wiring: the toggle, the sheet, the actions, the push prefill, the
//    Growth list, the migration's promises.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  hourLabel, slotLabel, tintLevel, ruleSentence, stripItems, outcomeLine, actionsFor, pushPrefill, RULE_LABEL,
} from "../lib/demand.mjs";

const peso = (c) => `₱${(c / 100).toLocaleString("en-US")}`;

test("137: hours and slot labels in both clocks", () => {
  assert.equal(hourLabel(7), "7 AM");
  assert.equal(hourLabel(12), "12 PM");
  assert.equal(hourLabel(0), "12 AM");
  assert.equal(hourLabel(18), "6 PM");
  assert.equal(hourLabel(7, "24h"), "07:00");
  assert.equal(slotLabel({ dow: 1, hr: 7, type_name: "Reformer" }), "Mon 7 AM Reformer");
  assert.equal(slotLabel({ dow: 7, hr: 18, type_name: "Mat" }, "24h"), "Sun 18:00 Mat");
});

test("137: the tint follows the average booked", () => {
  assert.equal(tintLevel(null), "none");
  assert.equal(tintLevel(0), "empty");
  assert.equal(tintLevel(1.5), "low");
  assert.equal(tintLevel(2.5), "mid");
  assert.equal(tintLevel(3), "fills");
  assert.equal(tintLevel(6), "high");
});

test("137: each live rule in plain words", () => {
  assert.equal(ruleSentence("make_core", { flex3: 3, n_weeks: 4 }),
    "Reached 3 or more in 3 of the last 4 weeks as flex. Make it core so it always runs.");
  assert.equal(ruleSentence("promote", { wanted: 3, wanted_by: { waitlist: 1, checkout: 1, open: 1 }, free_seats: 8 }),
    "3 members wanted this class and did not get in (1 joined the waitlist, 1 left a checkout, 1 opened the class and did not book), and 8 seats are free next time. Send a push.");
  assert.equal(ruleSentence("flex_it", { core_empty_paid: 2, n_weeks: 4, holding_week_cents: 40000 }, { money: peso }),
    "Paid the ₱400 holding fee with nobody booked in 2 of the last 4 weeks. Switch it to flex, so it runs only when it fills.");
  assert.equal(ruleSentence("consolidate", { n_weeks: 4, merge_into: { hr: 8, type_name: "Reformer", avg_booked: 4 }, holding_week_cents: 40000 }, { money: peso }),
    "Nobody booked in the last 4 weeks. 8 AM next door averages 4; fold it into that hour, or hide this slot. Saves the ₱400 holding fee a week.");
  assert.equal(ruleSentence("consolidate", { n_weeks: 4 }), "Nobody booked in the last 4 weeks. Hide this slot.");
  assert.equal(ruleSentence(null, null), "");
  for (const s of [ruleSentence("make_core", { flex3: 3, n_weeks: 4 }), ruleSentence("consolidate", { n_weeks: 4 })]) {
    assert.ok(!s.includes("—"), "no em dash");
  }
  assert.deepEqual(Object.keys(RULE_LABEL), ["make_core", "promote", "flex_it", "consolidate"]);
});

test("137: the strip, with the signals not yet recorded", () => {
  const strip = { week: "2026-11-30", bookings: 24, bookings_prev: 30, has_prev: true, prev_is_launch: false,
    wanted: 3, wanted_signals: 1, flex_lost_1: 1, holding_cents: 40000, holding_classes: 1, ran: 12, scheduled: 14,
    busiest: { dow: 6, hr: 8, booked: 4 } };
  const items = stripItems(strip, { money: peso });
  const by = Object.fromEntries(items.map((i) => [i.key, i]));
  assert.equal(by.bookings.value, "24");
  assert.equal(by.bookings.sub, "−6 on the week before");
  assert.equal(by.wanted.value, "3");
  assert.match(by.wanted.sub, /not yet recorded/);
  assert.equal(by.flex_lost_1.value, "1");
  assert.equal(by.holding.value, "₱400");
  assert.equal(by.holding.sub, "1 class");
  assert.equal(by.ran.value, "12 of 14");
  assert.equal(by.busiest.value, "Sat 8 AM");
  // Once the signals have four weeks, they count and the note goes.
  const ready = Object.fromEntries(stripItems(strip, { signalsReady: true, money: peso }).map((i) => [i.key, i]));
  assert.equal(ready.wanted.value, "4");
  assert.doesNotMatch(ready.wanted.sub, /not yet recorded/);
  // The week after launch does not compare against launch week as if it were normal.
  const afterLaunch = Object.fromEntries(stripItems({ ...strip, prev_is_launch: true }).map((i) => [i.key, i]));
  assert.equal(afterLaunch.bookings.sub, "the week before was launch week");
});

test("137: outcomes and the actions offered", () => {
  assert.equal(outcomeLine({ action: "make_core", ready: true, before: 6, after: 11 }),
    "Made core: 6 bookings in the 4 weeks before, 11 in the 4 weeks after.");
  assert.equal(outcomeLine({ action: "hide", ready: false }), "Hid the slot. The outcome shows four weeks after.");
  assert.deepEqual(actionsFor("make_core", "flex"), ["make_core"]);
  assert.deepEqual(actionsFor("promote", "core"), ["push"]);
  assert.deepEqual(actionsFor("flex_it", "core"), ["switch_flex"]);
  assert.deepEqual(actionsFor("consolidate", "core"), ["hide", "switch_flex"]);
  assert.deepEqual(actionsFor(null, "flex"), ["make_core", "hide"]);
  const p = pushPrefill({ dow: 5, hr: 7, type_name: "Reformer" }, { freeSeats: 8 });
  assert.equal(p.title, "Reformer Friday 7 AM");
  assert.equal(p.body, "8 spots are open in Reformer this Friday 7 AM. Tap to book yours.");
  assert.equal(p.link, "book");
  assert.ok(p.title.length <= 50 && p.body.length <= 150);
});

test("137: the beacon fires after render and after the answer, never awaited", () => {
  const beacon = readFileSync("lib/demand-beacon.ts", "utf8");
  assert.match(beacon, /navigator\.sendBeacon/);
  assert.match(beacon, /keepalive: true/);
  assert.ok(!/await /.test(beacon), "the beacon never awaits");
  const open = readFileSync("components/member/demand-open-beacon.tsx", "utf8");
  assert.match(open, /useEffect\(\(\) => \{\s*sendDemandSignal\("open", occurrenceId\);/);
  const body = readFileSync("components/member/class-detail-body.tsx", "utf8");
  assert.ok(body.includes("<DemandOpenBeacon occurrenceId={occ.id} />"));
  const btn = readFileSync("components/member/class-button.tsx", "utf8");
  const i = btn.indexOf("await (freeFirstEligible ? bookFirstFree(null, fd) : bookClass(null, fd))");
  const j = btn.indexOf('sendDemandSignal("refused"');
  assert.ok(i > 0 && j > i, "the refusal is sent after book_class answered");
  assert.ok(!btn.includes("await sendDemandSignal"));
  const route = readFileSync("app/api/member/demand-signal/route.ts", "utf8");
  assert.match(route, /if \(!user\) return done\(\);/);
  assert.match(route, /status: 204/);
  // book_class and the member read paths are untouched by this step.
  const actions = readFileSync("app/member/actions.ts", "utf8");
  assert.ok(!actions.includes("demand"));
});

test("137: wiring", () => {
  const page = readFileSync("app/staff/schedule/page.tsx", "utf8");
  assert.match(page, /label: "Classes"/);
  assert.match(page, /label: "Demand"/);
  assert.match(page, /searchParams\.layer === "demand"/);
  const board = readFileSync("app/staff/schedule/demand-board.tsx", "utf8");
  for (const s of ['data-testid="demand-strip"', 'data-testid="demand-sheet"', "This week&rsquo;s actions",
                   "Make core from ", "Switch to flex", "Hide this slot", "Send a push", "demand-budget", "demand-holding"]) {
    assert.ok(board.includes(s), s);
  }
  const act = readFileSync("app/staff/schedule/demand-actions.ts", "utf8");
  assert.match(act, /rpc\("demand_act"/);
  assert.match(act, /\/campaigns\/push\?/);
  const push = readFileSync("app/staff/campaigns/push/page.tsx", "utf8");
  assert.match(push, /prefill=/);
  const list = readFileSync("app/staff/retention/demand-list.tsx", "utf8");
  assert.match(list, /Timetable actions this week/);
  const mig = readFileSync("supabase/migrations/20260834120000_decision137_demand_insights.sql", "utf8");
  for (const s of ["create table demand_signals", "no foreign key", "interval '90 days'", "anon surface is %, expected 16",
                   "studiior-demand-weekly", "Raise the budget on their profile first"]) {
    assert.ok(mig.includes(s), s);
  }
  // demand_signals is declared without a references clause.
  const t = mig.slice(mig.indexOf("create table demand_signals"), mig.indexOf("create index demand_signals_studio_created"));
  assert.ok(!/references/i.test(t));
});
