import { test } from "node:test";
import assert from "node:assert/strict";
import { planBreakdown, planDateLabel, planClassesLabel, shortDate } from "../lib/plan-breakdown.mjs";

const row = (extra) => ({
  membership_id: extra.id, plan_id: "p", plan_name: extra.id, plan_type: "class_pack",
  status: "active", credits_remaining: 0, unlimited: false, expires_on: null, renews_on: null,
  frozen: false, freeze_end: null, usable: true, used_first: false, position: 1,
  complimentary: false, auto_renew: false, price_cents: 0, currency: "PHP",
  billing_interval: null, created_at: "2026-11-01T00:00:00Z", ...extra,
});
const TODAY = "2026-11-29";

test("two live packs: total, rows in position order, Used first on the first", () => {
  const b = planBreakdown([
    row({ id: "pack-b", credits_remaining: 10, expires_on: "2027-01-28", position: 2 }),
    row({ id: "pack-a", credits_remaining: 3, expires_on: "2026-12-10", position: 1, used_first: true }),
  ], TODAY);
  assert.equal(b.total, 13);
  assert.equal(b.totalLabel, "13");
  assert.deepEqual(b.rows.map((r) => r.membership_id), ["pack-a", "pack-b"]);
  assert.equal(b.rows[0].usedFirst, true);
  assert.equal(b.rows[1].usedFirst, false);
  assert.equal(b.rows[0].dateLabel, "Use by 10 Dec");
  assert.equal(b.rows[1].dateLabel, "Use by 28 Jan 2027");
});

test("Eleonor shape: intro 1 + pack 10 reads 11, intro first", () => {
  const b = planBreakdown([
    row({ id: "intro", plan_name: "Intro Offer", plan_type: "trial", status: "trialing",
          credits_remaining: 1, expires_on: "2026-12-04", position: 1, used_first: true }),
    row({ id: "pack", plan_name: "10-Class Pack", credits_remaining: 10, expires_on: "2027-01-28", position: 2 }),
  ], TODAY);
  assert.equal(b.totalLabel, "11");
  assert.equal(b.rows[0].plan_name, "Intro Offer");
  assert.equal(b.rows[0].classesLabel, "1 class");
  assert.equal(b.rows[1].classesLabel, "10 classes");
});

test("unlimited plus a pack reads Unlimited", () => {
  const b = planBreakdown([
    row({ id: "unl", plan_type: "recurring", unlimited: true, credits_remaining: null,
          renews_on: "2026-12-25", position: 1, used_first: true }),
    row({ id: "pack", credits_remaining: 5, expires_on: "2027-01-01", position: 2 }),
  ], TODAY);
  assert.equal(b.unlimited, true);
  assert.equal(b.totalLabel, "Unlimited");
  assert.equal(b.rows[0].classesLabel, "Unlimited");
  assert.equal(b.rows[0].dateLabel, "Renews 25 Dec");
});

test("a frozen plan is shown but not totalled", () => {
  const b = planBreakdown([
    row({ id: "live", credits_remaining: 4, expires_on: "2026-12-20", position: 1, used_first: true }),
    row({ id: "frz", credits_remaining: 8, expires_on: "2027-02-01", frozen: true,
          freeze_end: "2026-12-15", status: "frozen", position: 2 }),
  ], TODAY);
  assert.equal(b.total, 4);
  assert.equal(b.rows.length, 2);
  assert.equal(b.rows[1].dateLabel, "Frozen until 16 Dec"); // back on the day after the last frozen day
});

test("a frozen unlimited plan does not make the total Unlimited", () => {
  const b = planBreakdown([
    row({ id: "pack", credits_remaining: 2, expires_on: "2026-12-20", position: 1, used_first: true }),
    row({ id: "unl", plan_type: "recurring", unlimited: true, credits_remaining: null, frozen: true,
          freeze_end: "2026-12-31", position: 2 }),
  ], TODAY);
  assert.equal(b.totalLabel, "2");
});

test("no-expiry pack plus a dated intro: total, dated first, No expiry label", () => {
  const b = planBreakdown([
    row({ id: "open", credits_remaining: 5, expires_on: null, position: 2 }),
    row({ id: "intro", plan_type: "trial", credits_remaining: 2, expires_on: "2026-12-04",
          position: 1, used_first: true }),
  ], TODAY);
  assert.equal(b.total, 7);
  assert.equal(b.rows[0].membership_id, "intro");
  assert.equal(b.rows[0].usedFirst, true);
  assert.equal(b.rows[1].dateLabel, "No expiry");
});

test("labels and dates", () => {
  assert.equal(planClassesLabel(row({ id: "x", credits_remaining: 0 })), "0 classes");
  assert.equal(planDateLabel(row({ id: "x", plan_type: "recurring" }), TODAY), "No expiry");
  assert.equal(shortDate("2026-12-04", TODAY), "4 Dec");
  assert.equal(shortDate("2027-01-28", TODAY), "28 Jan 2027");
  assert.deepEqual(planBreakdown([], TODAY).hasPlans, false);
  assert.equal(planBreakdown(null, TODAY).totalLabel, "0");
});

test("no em dashes in any label", () => {
  const b = planBreakdown([row({ id: "a", credits_remaining: 1, expires_on: "2026-12-01", position: 1 })], TODAY);
  for (const r of b.rows) assert.ok(!/—/.test(r.classesLabel + r.dateLabel));
});
