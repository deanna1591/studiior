// Decision 146: the chart, the notes and who sees the pay overview.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { COACH_COLOURS, OTHER_NAME, monthName, chartBars, chartCoaches, changeFrom, projectionNotes, coachCounts } from "../lib/pay-overview.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const row = (month, id, cents) => ({ month, instructor_id: id, name: id.toUpperCase(), total_cents: cents, paid_classes: 1, average_cents: cents });

test("months are named from their date, whatever the machine's time zone", () => {
  assert.equal(monthName("2026-12-01"), "December 2026");
  assert.equal(monthName("2026-12-01", true), "Dec");
});

test("the parts of a bar add up to the month's total", () => {
  const rows = Array.from({ length: 10 }, (_, i) => row("2026-12-01", `c${i}`, (i + 1) * 100));
  const { bars, legend, max } = chartBars([{ month: "2026-12-01", total_cents: 5500 }, { month: "2026-11-01", total_cents: 0 }], rows);
  assert.equal(bars[0].parts.reduce((n, p) => n + p.cents, 0), 5500);
  assert.deepEqual(bars[1].parts, []);
  assert.equal(max, 5500);
  assert.equal(legend.length, 9);
  assert.equal(legend[8].name, OTHER_NAME);
  assert.equal(bars[0].parts.at(-1).cents, 300, "the two lowest paid are drawn together");
});

test("a coach keeps their colour when the order of pay changes", () => {
  const a = chartCoaches([row("2026-12-01", "a", 100), row("2026-12-01", "b", 900)]).shown;
  const b = chartCoaches([row("2026-12-01", "a", 900), row("2026-12-01", "b", 100)]).shown;
  assert.deepEqual(a, b);
  assert.deepEqual(a.map((c) => c.colour), COACH_COLOURS.slice(0, 2));
});

test("the change from last month", () => {
  assert.deepEqual(changeFrom(50, 100), { diff: -50, pct: -50, word: "less" });
  assert.deepEqual(changeFrom(100, 0), { diff: 100, pct: null, word: "more" });
  assert.equal(changeFrom(0, 0).word, "same");
});

test("the projection says what it leaves out", () => {
  const base = { classes: 10, expected_paid: 4, no_coach: 0, no_rate: 0 };
  assert.equal(projectionNotes(base).length, 1);
  assert.match(projectionNotes({ ...base, no_coach: 2 })[1], /^2 classes with no coach are left out/);
  assert.match(projectionNotes({ ...base, no_rate: 1 })[1], /^1 class with no pay rate on file is left out/);
});

test("a coach's line on the period page", () => {
  assert.equal(coachCounts({ taught: 1, holding: 0 }), "1 class taught");
  assert.equal(coachCounts({ taught: 5, holding: 2 }), "5 classes taught · 2 holding fees");
});

test("the Pay page turns everyone but owners and managers away before it reads anything", () => {
  for (const p of ["app/staff/pay/page.tsx", "app/staff/pay/[periodId]/page.tsx"]) {
    const s = read(p);
    assert.ok(s.indexOf("isManagerUp(ctx.role)") > 0 && s.indexOf("isManagerUp(ctx.role)") < s.indexOf("supabase.rpc("), p);
  }
  const view = read("components/pay/overview.tsx");
  assert.match(view, /projected/);
  assert.match(view, /Gift cards, merchandise and anything else are not counted/);
});
