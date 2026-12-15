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
  doneLabel, doneSummary, doneLine, doneActions, seriesScopeNote,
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
    "Nobody booked in the last 4 weeks. 8 AM next door averages 4; fold it into that hour, or hide this slot. Hiding does not save the ₱400 holding fee; switching it to flex does.");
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
  for (const s of ['data-testid="demand-strip"', 'data-testid="demand-sheet"', "Classes to promote",
                   "actionButtonLabel(chosen, n)", "Switch to flex", "Send a push", "demand-budget", "demand-holding"]) {
    assert.ok(board.includes(s), s);
  }
  const act = readFileSync("app/staff/schedule/demand-actions.ts", "utf8");
  assert.match(act, /rpc\("demand_act"/);
  assert.match(act, /\/campaigns\/push\?/);
  const push = readFileSync("app/staff/campaigns/push/page.tsx", "utf8");
  assert.match(push, /prefill=/);
  const list = readFileSync("app/staff/retention/demand-list.tsx", "utf8");
  assert.match(list, /Classes to promote this week/);
  const mig = readFileSync("supabase/migrations/20260834120000_decision137_demand_insights.sql", "utf8");
  for (const s of ["create table demand_signals", "no foreign key", "interval '90 days'", "anon surface is %, expected 16",
                   "studiior-demand-weekly", "Raise the budget on their profile first"]) {
    assert.ok(mig.includes(s), s);
  }
  // demand_signals is declared without a references clause.
  const t = mig.slice(mig.indexOf("create table demand_signals"), mig.indexOf("create index demand_signals_studio_created"));
  assert.ok(!/references/i.test(t));
});

// --- Decision 137 (a), Step 47: a demand action is done once a week ----------------

test("137 (a) 1: the done line and its expansion", () => {
  assert.equal(doneSummary(3), "3 done this week");
  assert.equal(doneSummary(1), "1 done this week");
  assert.equal(doneSummary(0), null);
  const d = { action: "make_core", rule: "make_core", at: "2026-12-06T21:55:26Z", who: "Deanna",
              slot: { dow: 6, hr: 14, type_key: "x", type_name: "Reformer Flow" } };
  assert.equal(doneLine(d, { tz: "Asia/Manila" }), "Sat 2 PM Reformer Flow: Made core, 7 Dec, Deanna");
  assert.equal(doneLine({ ...d, who: null }, { format: "24h", tz: "Asia/Manila" }), "Sat 14:00 Reformer Flow: Made core, 7 Dec");
  const board = readFileSync("app/staff/schedule/demand-board.tsx", "utf8");
  assert.ok(board.includes('data-testid="demand-done"'));
  assert.ok(board.includes("aria-expanded={showDone}"));
  assert.ok(board.includes("{doneSummary(done.length)}"));
  assert.ok(!board.includes('{s?.done && <span className="ml-1 text-[12px] text-lime-text">Done</span>}'),
    "a done slot is no longer listed with a Done tag; it has left the list");
  const list = readFileSync("app/staff/retention/demand-list.tsx", "utf8");
  assert.ok(list.includes('data-testid="demand-list-done"') && list.includes("doneSummary(done.length)"));
});

test("137 (a) 2 and 3: the repeat refused and outcomes deduplicated, in the migration", () => {
  const mig = readFileSync("supabase/migrations/20260834130000_decision137a_demand_once.sql", "utf8");
  assert.ok(mig.includes("raise exception 'Already done.' using errcode = 'PT409'"));
  assert.ok(mig.includes("pg_advisory_xact_lock"));
  // the refusal comes before any change and before the audit insert
  const i = mig.indexOf("raise exception 'Already done.'");
  assert.ok(i > 0 && i < mig.indexOf("set_series_guarantee(o.series_id, 'core'") && i < mig.indexOf("insert into audit_logs (studio_id, actor_user_id, action"));
  assert.ok(mig.includes("select distinct on (date_trunc('week', (a0.created_at at time zone v_tz)::date)"));
  assert.ok(!/delete\s+from\s+audit_logs/i.test(mig), "no audit row is deleted");
  assert.ok(mig.includes("'done_this_week', v_done"));
  const act = readFileSync("app/staff/schedule/demand-actions.ts", "utf8");
  assert.ok(act.includes('already: error.message === "Already done."'));
});

test("137 (a) 4: the button turns into Done with the date at once", () => {
  assert.equal(doneLabel("2026-12-06T21:55:26Z", "Asia/Manila"), "Done 7 Dec");
  assert.deepEqual(doneActions({ done: { action: "hide", at: "t" }, done_all: [{ action: "make_core", at: "a" }, { action: "hide", at: "t" }] })
    .map((x) => x.action), ["make_core", "hide"]);
  assert.deepEqual(doneActions({ done: { action: "hide", at: "t" } }).map((x) => x.action), ["hide"]);
  assert.deepEqual(doneActions(null), []);
  const board = readFileSync("app/staff/schedule/demand-board.tsx", "utf8");
  // the state is set as soon as demandAct answers, before the refresh
  const set = board.indexOf("setDoneNow((d) => ({ ...d, [action]: new Date().toISOString() }))");
  const refresh = board.indexOf("router.refresh()", set);
  assert.ok(set > 0 && refresh > set);
  // 137 (b): the apply button reads Done with the date once nothing is left to tick
  assert.ok(board.includes("doneLabel(doneAt[chosen] as string, tz) : actionButtonLabel(chosen, n)"));
  assert.ok(board.includes("{doneAt.push ? doneLabel(doneAt.push, tz) : \"Send a push\"}"));
  // the sheet reads the slot from the latest layer, and resets per slot
  assert.ok(board.includes("layer.slots.find((s) => keyOf(s) === openKey)"));
  assert.ok(board.includes('<SlotSheet key={openKey ?? ""}'));
});

test("137 (a) 5: a series action on a two-weekday series says what it touches", () => {
  assert.equal(seriesScopeNote({ dow: 6, hr: 14 }, [5, 6]),
    "This series also runs on Friday. Only its Saturday 2 PM classes change, and Saturdays added to the timetable later take the series' own tier.");
  assert.equal(seriesScopeNote({ dow: 2, hr: 18 }, [2, 4, 6], "24h"),
    "This series also runs on Thursday and Saturday. Only its Tuesday 18:00 classes change, and Tuesdays added to the timetable later take the series' own tier.");
  assert.equal(seriesScopeNote({ dow: 1, hr: 7 }, [1]), null);
  assert.equal(seriesScopeNote({ dow: 1, hr: 7 }, null), null);
  assert.ok(!seriesScopeNote({ dow: 6, hr: 14 }, [5, 6]).includes("\u2014"), "no em dash");
  const mig = readFileSync("supabase/migrations/20260834130000_decision137a_demand_once.sql", "utf8");
  assert.ok(mig.includes("v_res := demand_weekday_tier_run(o.series_id, v_dow, v_hr, 'core'::guarantee_tier, null, v_from);"));
  assert.ok(mig.includes("v_res := demand_weekday_tier_run(o.series_id, v_dow, v_hr, 'flex'::guarantee_tier, coalesce(v_flexmin, 2), v_from);"));
  const helper = mig.slice(mig.indexOf("create or replace function demand_weekday_tier_run"), mig.indexOf("create or replace function demand_layer"));
  assert.ok(!/update class_series/i.test(helper), "the series row is not touched");
  const board = readFileSync("app/staff/schedule/demand-board.tsx", "utf8");
  assert.ok(board.includes('data-testid="demand-series-note"'));
});

// --- Decision 137 (b): an action shows the classes it will change ---------------------
import {
  atTarget, tickable, initialTicks, splitClasses, alsoLabel, actionButtonLabel, SERIES_NOTE,
  seriesTickLabel, lateFlexLine, appliedPhrase, slotHref,
} from "../lib/demand.mjs";

const cls = (o) => ({ occurrence_id: o.id, starts_at: `${o.date}T06:00:00Z`, date: o.date, dow: o.dow ?? 6, hr: 14,
  own: o.own ?? true, coach: "Ann", instructor_id: "i", booked: o.booked ?? 0, paid: o.booked ?? 0, capacity: 6,
  tier: o.tier ?? "flex", hidden: !!o.hidden, late_flex: !!o.late });

test("137 (b) 5: the button label, singular and plural", () => {
  assert.equal(actionButtonLabel("make_core", 4), "Make core for 4 classes");
  assert.equal(actionButtonLabel("make_core", 1), "Make core for 1 class");
  assert.equal(actionButtonLabel("switch_flex", 3), "Switch 3 to flex");
  assert.equal(actionButtonLabel("switch_flex", 1), "Switch 1 to flex");
  assert.equal(actionButtonLabel("hide", 2), "Hide 2 classes");
  assert.equal(actionButtonLabel("hide", 1), "Hide 1 class");
  assert.equal(actionButtonLabel("make_core", 0), "Make core for 0 classes");
  const board = readFileSync("app/staff/schedule/demand-board.tsx", "utf8");
  assert.ok(board.includes("disabled={pending || n === 0 || legacyDone || !data}"), "disabled with nothing ticked");
});

test("137 (b) 1 and 4: pre-ticks are the slot's own classes that can change; already there is greyed", () => {
  const list = [
    cls({ id: "a", date: "2026-12-12" }),
    cls({ id: "b", date: "2026-12-19", tier: "core" }),
    cls({ id: "c", date: "2026-12-26", booked: 2 }),
    cls({ id: "f", date: "2026-12-11", dow: 5, own: false }),
    cls({ id: "h", date: "2027-01-02", hidden: true }),
  ];
  assert.deepEqual(initialTicks(list, "make_core", {}), ["a", "c", "h"]);
  assert.deepEqual(initialTicks(list, "switch_flex", {}), ["b"]);
  assert.deepEqual(initialTicks(list, "hide", {}), ["a", "b", "c"]);
  assert.equal(atTarget(list[1], "make_core"), true);
  assert.equal(atTarget({ ...list[1], tier: "always" }, "make_core"), true);
  assert.equal(atTarget(list[4], "hide"), true);
  // applied this week (the repeat rule) is greyed too
  assert.equal(tickable(list[0], "make_core", { make_core: ["a"] }), false);
  assert.deepEqual(initialTicks(list, "make_core", { make_core: ["a"] }), ["c", "h"]);
  assert.deepEqual(initialTicks(null, "make_core", null), []);
});

test("137 (b) 1 and 2: 8 weeks then Show more; the other weekdays collapsed with a count", () => {
  const own = Array.from({ length: 10 }, (_, k) => cls({ id: `o${k}`, date: new Date(Date.UTC(2026, 11, 12 + 7 * k)).toISOString().slice(0, 10) }));
  const fri = Array.from({ length: 12 }, (_, k) => cls({ id: `f${k}`, dow: 5, own: false, date: new Date(Date.UTC(2026, 11, 11 + 7 * k)).toISOString().slice(0, 10) }));
  const g = splitClasses([...own, ...fri], { today: "2026-12-07", weeks: 8 });
  assert.equal(g.main.length, 8);
  assert.equal(g.more.length, 2);
  assert.equal(g.also.length, 12);
  assert.equal(alsoLabel(g.also), "12 more classes on Fri");
  assert.equal(alsoLabel([fri[0]]), "1 more class on Fri");
  assert.equal(alsoLabel([fri[0], { ...fri[1], dow: 1 }]), "2 more classes on Mon and Fri");
  assert.equal(alsoLabel([]), null);
  const board = readFileSync("app/staff/schedule/demand-board.tsx", "utf8");
  assert.ok(board.includes("const [showAlso, setShowAlso] = useState(false);"), "collapsed by default");
  assert.ok(board.includes("Show more ({groups.more.length})"));
});

test("137 (b) 3 and 6: the 21 (h) line, the note and the one-weekday tick", () => {
  const line = lateFlexLine(1, (c) => `₱${c / 100}`);
  assert.equal(line, "This class has 1 booked and its cut-off has passed. Switching to Flex cancels it now and pays the coach ₱0.");
  assert.equal(SERIES_NOTE, "New classes in this series keep the series' current setting. Change it in Series if you want every future class to follow.");
  assert.equal(seriesTickLabel("2027-02-02"), "Also set the series from 2 Feb so future classes follow");
  for (const t of [line, SERIES_NOTE, seriesTickLabel("2027-02-02")]) assert.ok(!t.includes("—"), "no em dash");
  const board = readFileSync("app/staff/schedule/demand-board.tsx", "utf8");
  assert.ok(board.includes('const [setSeries, setSetSeries] = useState(true);'), "ticked by default");
  // Step 53 (137 (c)): Hide and Unhide share the visibility rule.
  assert.ok(board.includes('const visibility = chosen === "hide" || chosen === "unhide";'), "Hide and Unhide are the visibility actions");
  assert.ok(board.includes('!visibility && !!data?.one_weekday'), "the tick is not offered for Hide or Unhide");
  assert.ok(board.includes('!visibility && !!data?.series_id && !data.one_weekday'), "the note on a multi-weekday series");
  assert.ok(board.includes('on && action === "switch_flex" && c.late_flex'), "21 (h) only for ticked late classes on flex");
});

test("137 (b) 9 and 10: the done line carries the count and dates; Growth links to the sheet", () => {
  assert.equal(appliedPhrase("make_core", 4, "2026-12-12", "2027-01-02"), "Made core for 4 classes (12 Dec to 2 Jan)");
  assert.equal(appliedPhrase("switch_flex", 1, "2026-12-12", "2026-12-12"), "Switched 1 to flex (12 Dec)");
  assert.equal(appliedPhrase("hide", 2, "2026-12-12", "2026-12-19"), "Hid 2 classes (12 Dec to 19 Dec)");
  assert.equal(appliedPhrase("make_core", null), "Made core");
  const d = { action: "make_core", rule: "make_core", at: "2026-12-06T21:55:26Z", who: "Deanna", count: 4, first: "2026-12-12", last: "2027-01-02",
              slot: { dow: 6, hr: 14, type_key: "x", type_name: "Reformer Flow" } };
  assert.equal(doneLine(d, { tz: "Asia/Manila" }), "Sat 2 PM Reformer Flow: Made core for 4 classes (12 Dec to 2 Jan), 7 Dec, Deanna");
  assert.equal(slotHref({ dow: 6, hr: 14, type_key: "abc" }), "/schedule?layer=demand&slot=6-14-abc");
  assert.equal(slotHref({ dow: 1, hr: 7, type_key: "name:mat flow" }), "/schedule?layer=demand&slot=1-7-name%3Amat%20flow");
  const list = readFileSync("app/staff/retention/demand-list.tsx", "utf8");
  assert.ok(list.includes("href={slotHref(a)}"));
  const page = readFileSync("app/staff/schedule/page.tsx", "utf8");
  assert.ok(page.includes("slot={typeof searchParams.slot === \"string\" ? searchParams.slot : null}"));
  const act = readFileSync("app/staff/schedule/demand-actions.ts", "utf8");
  assert.ok(act.includes('rpc("demand_slot_classes"') && act.includes("p_occurrence_ids") && act.includes("p_set_series"));
});
