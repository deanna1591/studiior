// Decision 148: the chart arithmetic, the words, and who sees the overviews.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, existsSync } from "node:fs";
import { colX, gapShapes, linePieces, shownLabels, ticks, trend, valY } from "../lib/charts.mjs";
import * as w from "../lib/owner-overview.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const peso = (c) => `₱${Math.round(c / 100).toLocaleString("en-GB")}`;
const span = (o = {}) => ({ from: "2026-12-01", to: "2026-12-16", open_days: 16, income_cents: 0, pay_cents: 0, received_cents: 0, signups: 0, paying: 0, intro: 0, paid_of: 0, paid_n: 0, stay_of: 0, stay_n: 0, ...o });
const week = (d, o = {}) => ({ week: d, launch: false, running: false, holiday: false, income_cents: 0, pay_cents: 0, received_cents: 0, signups: 0, new: 0, active: 0, lapsed: 0, paying: 0, paid_of: 0, paid_n: 0, stay_of: 0, stay_n: 0, sched: 0, ran: 0, cancelled: 0, coming: 0, booked: 0, ...o });
const over = (o = {}) => ({ today: "2026-12-16", stay_from: "2027-01-04", now: span(), before: span({ from: "2026-11-01", to: "2026-11-16", open_days: 8 }), weeks: [], ...o });

test("gridlines are round and cover the highest value", () => {
  assert.deepEqual(ticks(2875000), [0, 1000000, 2000000, 3000000]);
  for (const m of [1, 2, 7, 33, 119, 999, 123456]) { const t = ticks(m); assert.ok(t[0] === 0 && t.at(-1) >= m && t.length <= 5, `${m}: ${t}`); }
  assert.deepEqual(ticks(0), [0]);
});

test("the shaded space splits where the lines cross", () => {
  const s = gapShapes([0, 10], [10, 0], 10);
  assert.deepEqual(s.map((x) => x.up), [false, true]);
  assert.deepEqual(s[0].points[1], [50, 50]);
  assert.deepEqual(gapShapes([5, 6], [1, 2], 10).map((x) => [x.up, x.points.length]), [[true, 4]]);
  assert.equal(gapShapes([5, 5], [5, 5], 10).length, 0);
});

test("points sit in the middle of their column, and a gap breaks a line", () => {
  assert.equal(colX(0, 4), 12.5); assert.equal(valY(0, 10), 100); assert.equal(valY(10, 10), 0);
  assert.equal(linePieces([1, null, 2, 3], 10).length, 2);
  assert.equal(trend([null, 4]), null);
  assert.deepEqual(trend([-10, 0]).map((p) => p[1]), [100, 0]);
  const l = shownLabels(26, 6); assert.ok(l.filter(Boolean).length <= 6 && l.at(-1));
});

test("no change is shown until last month held 14 open days", () => {
  const early = w.cards(over(), peso);
  assert.ok(early.every((c) => c.change === null));
  assert.match(w.comparison(over()).why, /open only 8 days from 1 to 16 Nov, and a fair comparison needs 14/);
  const later = w.cards(over({ now: span({ income_cents: 150000, pay_cents: 100000, signups: 4 }), before: span({ from: "2026-11-01", to: "2026-11-16", open_days: 16, income_cents: 100000, pay_cents: 100000, signups: 5 }) }), peso);
  const by = Object.fromEntries(later.map((c) => [c.key, c.change]));
  assert.equal(by.income, "₱500 more (+50%) than 1 to 16 Nov");
  assert.equal(by.pay, "the same as 1 to 16 Nov");
  assert.equal(by.net, "₱500 better than 1 to 16 Nov");
  assert.equal(by.signups, "1 fewer than 1 to 16 Nov");
});

test("profit is by seats used, and money received is its own card", () => {
  const c = w.cards(over({ now: span({ income_cents: 2779000, pay_cents: 3387500, received_cents: 1319600 }) }), peso);
  const by = Object.fromEntries(c.map((x) => [x.key, x]));
  assert.equal(by.net.label, "Loss"); assert.equal(by.net.value, "₱6,085");
  assert.equal(by.received.label, "Money received"); assert.match(by.received.sub, /After coach pay, ₱20,679 short/);
  assert.doesNotMatch(by.income.sub + by.net.sub, /received/i);
  assert.equal(c.length, 8);
});

test("a rate needs ten people, and the 4 week figure waits for its date", () => {
  const get = (o, k) => w.cards(over(o), peso).find((c) => c.key === k);
  assert.equal(get({ now: span({ paid_of: 67, paid_n: 10 }) }, "bought").value, "15%");
  const few = get({ now: span({ paid_of: 9, paid_n: 2 }) }, "bought");
  assert.equal(few.value, "2"); assert.match(few.sub, /too few for a rate/);
  assert.equal(get({}, "stay").value, "Too early"); assert.match(get({}, "stay").sub, /From 4 January/);
  assert.equal(get({ today: "2027-01-10", now: span({ stay_of: 20, stay_n: 5 }) }, "stay").value, "25%");
});

test("sentences skip the running week and the holiday weeks", () => {
  const weeks = [week("2026-12-07", { income_cents: 100000, pay_cents: 300000, booked: 30, sched: 10, ran: 4, cancelled: 6, active: 9, new: 1, lapsed: 2 }),
    week("2026-12-14", { income_cents: 200000, pay_cents: 300000, booked: 37, sched: 10, ran: 5, cancelled: 5, active: 12, new: 3, lapsed: 4 }),
    week("2026-12-21", { holiday: true, income_cents: 9 }), week("2026-12-28", { holiday: true }), week("2027-01-04", { running: true })];
  assert.equal(w.weeklySentence(weeks, peso), "In the week of 14 December, classes earned ₱2,000 against ₱3,000 of coach pay, a loss of ₱1,000. That is ₱1,000 better than the week of 7 December.");
  assert.equal(w.bookingsSentence(weeks), "37 bookings in the week of 14 December, 7 more than the week of 7 December.");
  assert.match(w.ranSentence(weeks), /^5 of 10 classes ran in the week of 14 December; 5 were cancelled/);
  assert.equal(w.membersSentence(weeks), "In the 4 weeks to 20 December, 12 people came, 3 more than a week before. 3 people took a first class that week, and 4 had stopped coming with no plan.");
  assert.match(w.weeklySentence([week("2027-01-04", { running: true })], peso), /first full week has not ended/);
});

test("the funnel names its biggest drop and only rates ten or more", () => {
  const f = { signed: 313, booked: 218, came: 114, bought: 18, again: 3, bought_not_came: 1 };
  assert.deepEqual(w.funnelSteps(f).map((s) => s.rate), [null, 70, 52, 16, 17]);
  assert.match(w.funnelSentence(f), /The biggest drop is from came to bought, 16%\. 1 more person has bought and not come yet\. People who joined lately/);
  assert.equal(w.funnelSteps({ ...f, came: 5 })[3].rate, null);
  assert.match(w.funnelSentence({ ...f, signed: 0 }), /Nobody has signed up/);
});

test("plan bars add up to the month and keep long names short", () => {
  const months = [{ month: "2026-11-01", total_cents: 5500 }, { month: "2026-12-01", total_cents: 0 }];
  const rows = Array.from({ length: 10 }, (_, i) => ({ month: "2026-11-01", key: `p${i}`, name: `Plan ${i} (only the first 20)`, cents: (i + 1) * 100, n: 1 }));
  const { bars, legend } = w.planBars(months, rows);
  assert.equal(bars[0].parts.reduce((n, p) => n + p.value, 0), 5500);
  assert.equal(legend.at(-1).name, "Other plans"); assert.equal(legend[0].name.includes("("), false);
  assert.equal(w.plansSentence(months, rows, peso), "Nothing has been received in December so far. All of November brought ₱55.");
});

test("the heat map and the slots say what they show", () => {
  const h = (label, o = {}) => ({ dow: 1, hr: 7, types: ["REFORMER"], sched: 4, ran: 1, booked: 3, capacity: 24, costed: 1, income_cents: 0, pay_cents: 40000, label, ...o });
  assert.equal(w.heatSentence({ from: "2026-11-16", to: "2026-12-13", hours: [h("earning"), h("losing"), h("losing"), h("idle"), h("early")] }),
    "From 16 November to 13 December, of 5 hours on the timetable, 1 earned and 2 lost money. 1 cost nothing and earned nothing, because no class ran. 1 has too few weeks to say.");
  assert.deepEqual(w.hourFacts(h("losing"), peso), ["1 of 4 ran", "3 of 24 places booked (13%)", "₱0 in class income, ₱400 in coach pay, a loss of ₱400"]);
  const s = (dow, hr, net) => ({ dow, hr, type_name: "REFORMER FLOW", net_cents: net });
  assert.equal(w.slotsSentence({ best: [s(5, 19, 66400)], worst: [s(1, 11, -360000)] }, peso), "Friday 7 PM Reformer Flow earned the most, ₱664 after coach pay. Monday 11 AM Reformer Flow lost the most, ₱3,600.");
  assert.match(w.slotsSentence({ best: [], worst: [] }, peso), /No class has earned or cost/);
});

test("both overviews load after the page, say when they fail, and the Tier card is gone", () => {
  for (const [p, rpc] of [["app/staff/retention/owner-overview.tsx", "owner_overview"], ["app/staff/schedule/class-overview.tsx", "class_overview"]]) {
    const s = read(p); assert.ok(s.includes(`rpc("${rpc}"`)); assert.match(s, /BlockError/); assert.match(s, /BlockEmpty/);
  }
  assert.match(read("app/staff/retention/page.tsx"), /\{manager && \(\s*<Suspense/);
  assert.match(read("app/staff/schedule/page.tsx"), /<Suspense[\s\S]*ClassOverviewSection/);
  assert.equal(existsSync(new URL("../components/dashboard/tier-suggestions.tsx", import.meta.url)), false);
  assert.doesNotMatch(read("app/staff/page.tsx"), /TierSuggestions/);
  assert.match(read("app/staff/series/page.tsx"), /tier_suggestions/);
  assert.match(read("components/pay/overview.tsx"), /StackedBars/);
});

test("no em dashes in the words", () => {
  for (const p of ["lib/owner-overview.mjs", "components/charts.tsx", "components/heat-map.tsx", "app/staff/retention/owner-overview.tsx", "app/staff/schedule/class-overview.tsx"])
    assert.equal(read(p).includes("—"), false, p);
});
