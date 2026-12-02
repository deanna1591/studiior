import { test } from "node:test";
import assert from "node:assert/strict";
import { classPayFor, workedLine } from "../lib/pay-card.mjs";
import { formatMoney } from "../lib/format-money.mjs";

const peso = (c) => formatMoney(c, "PHP");
const standard = { base_rate_cents: 90000, per_head_rate_cents: 7500, per_head_threshold: 2,
                   full_house_total_cents: 140000, full_house_bonus_cents: 0 };

test("the standard card's worked line matches the term sheet", () => {
  assert.equal(workedLine(standard, 6, peso), "1 to 2 pax ₱900 · 3 ₱975 · 4 ₱1,050 · 5 ₱1,125 · 6 ₱1,400");
});

test("the standard card prices 6, 4 and 1 heads at 1,400, 1,050 and 900", () => {
  assert.equal(classPayFor(standard, 6, 6), 140000);
  assert.equal(classPayFor(standard, 4, 6), 105000);
  assert.equal(classPayFor(standard, 1, 6), 90000);
});

test("an old card with no total pays the bonus on top at a full house", () => {
  const old = { ...standard, full_house_total_cents: null, full_house_bonus_cents: 140000 };
  assert.equal(classPayFor(old, 6, 6), 90000 + 4 * 7500 + 140000);
  assert.equal(classPayFor(old, 5, 6), 112500);
});

test("the line follows the room size and the per-head count", () => {
  assert.equal(workedLine(standard, 4, peso), "1 to 2 pax ₱900 · 3 ₱975 · 4 ₱1,400");
  assert.equal(workedLine({ ...standard, per_head_threshold: 1 }, 3, peso), "1 pax ₱900 · 2 ₱975 · 3 ₱1,400");
  assert.equal(workedLine({ ...standard, per_head_threshold: 0 }, 2, peso), "1 pax ₱975 · 2 ₱1,400");
});
