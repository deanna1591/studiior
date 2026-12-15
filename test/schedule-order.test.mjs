// Decision 143: dated lists read in start order, ties broken by id, grouped by
// the studio's own day. Run: node --test test/schedule-order.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { sortByStart, groupByStudioDay, nextClass, studioDayKey, studioDayLabel } from "../lib/schedule-order.mjs";

const TZ = "Asia/Manila";
// Wed 16 Dec 2026, 8:00 AM in Manila.
const NOW = "2026-12-16T00:00:00Z";
const at = (d, t) => new Date(`${d}T${t}:00+08:00`).toISOString();
const row = (id, d, t, label) => ({ occurrence_id: id, starts_at: at(d, t), local_start: label });

// The times a coach reported, on one day.
const DAY = [
  row("g", "2026-12-16", "09:00", "9:00 AM"),
  row("f", "2026-12-16", "10:00", "10:00 AM"),
  row("e", "2026-12-16", "11:00", "11:00 AM"),
  row("d", "2026-12-16", "12:00", "12:00 PM"),
  row("a", "2026-12-16", "13:00", "1:00 PM"),
  row("b", "2026-12-16", "13:00", "1:00 PM"),
  row("c", "2026-12-16", "20:00", "8:00 PM"),
];
const NEXT = [
  row("h", "2026-12-16", "22:30", "10:30 PM"),
  row("i", "2026-12-17", "07:00", "7:00 AM"),
  row("j", "2026-12-18", "00:00", "12:00 AM"),
];
const ALL = [...DAY, ...NEXT];
const ids = (rows) => rows.map((r) => r.occurrence_id).join("");
const shuffle = (a) => {
  const x = [...a];
  for (let i = x.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [x[i], x[j]] = [x[j], x[i]]; }
  return x;
};

test("10 AM comes before 1 PM, and the written time is not what sorts", () => {
  assert.equal(ids(sortByStart(shuffle(DAY))), "gfedabc");
  const asText = [...DAY].sort((a, b) => a.local_start.localeCompare(b.local_start));
  assert.notEqual(ids(asText), "gfedabc");
});

test("two classes at the same start keep id order", () => {
  assert.equal(ids(sortByStart([DAY[5], DAY[4]])), "ab");
  assert.equal(ids(sortByStart([DAY[4], DAY[5]])), "ab");
});

test("the same instant written with different offsets is a tie", () => {
  const rows = [{ id: "2", starts_at: "2026-12-16T13:00:00+08:00" }, { id: "1", starts_at: "2026-12-16T05:00:00Z" }];
  assert.deepEqual(sortByStart(rows).map((r) => r.id), ["1", "2"]);
});

test("a 10:30 PM Manila class stays on its Manila day, midnight starts the next", () => {
  const g = groupByStudioDay(ALL, { timeZone: TZ, now: NOW });
  assert.deepEqual(g.map((d) => [d.label, ids(d.items)]), [["Today", "gfedabch"], ["Tomorrow", "i"], ["Fri 18 Dec", "j"]]);
  assert.equal(studioDayKey(at("2026-12-16", "22:30"), TZ), "2026-12-16");
  // 7:00 AM in Manila is still the day before in UTC.
  assert.equal(studioDayKey(at("2026-12-17", "07:00"), TZ), "2026-12-17");
});

test("headers: Today, Tomorrow, then Wed 16 Dec", () => {
  assert.equal(studioDayLabel("2026-12-16", "2026-12-16"), "Today");
  assert.equal(studioDayLabel("2026-12-17", "2026-12-16"), "Tomorrow");
  assert.equal(studioDayLabel("2026-12-16", "2026-12-14"), "Wed 16 Dec");
  assert.equal(studioDayLabel("2027-01-01", "2026-12-31"), "Tomorrow");
  assert.equal(studioDayLabel("2026-12-15", "2026-12-16"), "Tue 15 Dec");
});

test("shuffled 50 times, always the same order and the same groups", () => {
  const want = JSON.stringify(groupByStudioDay(ALL, { timeZone: TZ, now: NOW }));
  for (let i = 0; i < 50; i++) {
    const s = shuffle(ALL);
    assert.equal(ids(sortByStart(s)), "gfedabchij");
    assert.equal(JSON.stringify(groupByStudioDay(s, { timeZone: TZ, now: NOW })), want);
  }
});

test("no row is dropped or changed, and the input is left alone", () => {
  const input = [...DAY, { occurrence_id: "z", starts_at: null, local_date: "2026-12-16" }];
  const before = JSON.stringify(input);
  const out = sortByStart(input);
  assert.equal(out.length, input.length);
  assert.equal(ids(out).at(-1), "z");
  assert.ok(out.every((r) => input.includes(r)));
  assert.equal(JSON.stringify(input), before);
  const g = groupByStudioDay(input, { timeZone: TZ, now: NOW, day: (r) => r.local_date });
  assert.equal(g.length, 1);
  assert.equal(g[0].items.length, input.length);
  assert.deepEqual(sortByStart(null), []);
});

test("classes and pending claims merge into one order", () => {
  const rows = [{ klass: DAY[4] }, { pending: { occurrence_id: "p", starts_at: at("2026-12-16", "10:30") } }, { klass: DAY[1] }];
  const g = groupByStudioDay(rows, {
    timeZone: TZ, now: NOW,
    start: (r) => (r.klass ?? r.pending).starts_at, id: (r) => (r.klass ?? r.pending).occurrence_id,
  });
  assert.deepEqual(g[0].items.map((r) => (r.klass ?? r.pending).occurrence_id), ["f", "p", "a"]);
});

// ---- Decision 143 (a): coach Home's next class, and the day of an early class ----
const cls = (id, d, t, mins = 50) => {
  const starts_at = at(d, t);
  return { occurrence_id: id, starts_at, ends_at: new Date(Date.parse(starts_at) + mins * 60000).toISOString() };
};
const WEEK = [cls("late", "2026-12-16", "22:30"), cls("early", "2026-12-16", "08:00"), cls("tmrw", "2026-12-17", "07:00")];

test("next class: one that ended earlier today is skipped", () => {
  assert.equal(nextClass(WEEK, at("2026-12-16", "12:00")).occurrence_id, "late");
  assert.equal(nextClass(WEEK, at("2026-12-16", "08:50")).occurrence_id, "late");
});

test("next class: one in progress still shows, as does one not yet started", () => {
  assert.equal(nextClass(WEEK, at("2026-12-16", "08:49")).occurrence_id, "early");
  assert.equal(nextClass(WEEK, at("2026-12-16", "06:00")).occurrence_id, "early");
});

test("next class: a 10:30 PM class stays on its Manila day", () => {
  const n = nextClass(WEEK, at("2026-12-16", "23:00"));
  assert.equal(n.occurrence_id, "late");
  assert.equal(studioDayKey(n.starts_at, TZ), "2026-12-16");
});

test("next class: none left today gives the next day's, none at all gives none", () => {
  const n = nextClass(WEEK, at("2026-12-16", "23:30"));
  assert.equal(n.occurrence_id, "tmrw");
  assert.equal(studioDayKey(n.starts_at, TZ), "2026-12-17");
  assert.equal(nextClass(WEEK, at("2026-12-17", "12:00")), null);
  assert.equal(nextClass([], NOW), null);
  assert.equal(nextClass(null, NOW), null);
});

test("next class: one running past midnight still shows", () => {
  const over = cls("over", "2026-12-16", "23:30");
  assert.equal(nextClass([...WEEK, over], at("2026-12-17", "00:10")).occurrence_id, "over");
});

test("a 7:00 AM Manila class is on its Manila day, as the cover requests page reads it", () => {
  const iso = "2026-12-16T23:00:00+00:00";
  assert.equal(studioDayKey(iso, TZ), "2026-12-17");
  assert.notEqual(iso.slice(0, 10), "2026-12-17");
});
