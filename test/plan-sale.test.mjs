// Decision 132: the sale window helpers the staff list and every buy screen share.
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  NOT_ON_SALE_TAG, ENDED_SENTENCE, saleState, isOnSale, saleDate, saleChip, saleRefusal,
  localInputToIso, isoToLocalInput,
} from "../lib/plan-sale.mjs";

const TZ = "Asia/Manila";
const NOW = Date.parse("2026-12-04T04:00:00Z"); // 12:00 in Manila, 4 Dec 2026

test("no window is always on sale", () => {
  assert.equal(saleState({}, NOW), "on");
  assert.equal(isOnSale(null, NOW), true);
  assert.equal(saleChip({}, TZ, NOW), null);
  assert.equal(saleRefusal({}, TZ, "12h", NOW), null);
});

test("before, on and after the window", () => {
  const before = { sale_starts_at: "2026-12-15T01:00:00Z" };
  const inside = { sale_starts_at: "2026-12-01T00:00:00Z", sale_ends_at: "2026-12-20T15:59:00Z" };
  const after = { sale_ends_at: "2026-12-03T00:00:00Z" };
  assert.equal(saleState(before, NOW), "before");
  assert.equal(saleState(inside, NOW), "on");
  assert.equal(saleState(after, NOW), "after");
  assert.equal(isOnSale(before, NOW), false);
  assert.equal(isOnSale(after, NOW), false);
  // The end is exclusive: at the end instant it has ended.
  assert.equal(saleState({ sale_ends_at: new Date(NOW).toISOString() }, NOW), "after");
});

test("the three chips", () => {
  assert.equal(saleChip({ sale_starts_at: "2026-12-15T01:00:00Z" }, TZ, NOW), "Starts 15 Dec");
  assert.equal(saleChip({ sale_ends_at: "2026-12-20T15:59:00Z" }, TZ, NOW), "Ends 20 Dec");
  assert.equal(saleChip({ sale_ends_at: "2026-12-03T00:00:00Z" }, TZ, NOW), "Ended");
});

test("dates are in studio time, with the year only when it differs", () => {
  // 16:30 UTC on 31 Dec is 00:30 on 1 Jan in Manila.
  assert.equal(saleDate("2026-12-31T16:30:00Z", TZ, NOW), "1 Jan 2027");
  assert.equal(saleDate("2026-12-31T15:30:00Z", TZ, NOW), "31 Dec");
});

test("the refusal sentences match the SQL", () => {
  assert.equal(ENDED_SENTENCE, "This offer has ended.");
  assert.equal(NOT_ON_SALE_TAG, "Not on sale");
  assert.equal(saleRefusal({ sale_ends_at: "2026-12-03T00:00:00Z" }, TZ, "12h", NOW), "This offer has ended.");
  assert.equal(
    saleRefusal({ sale_starts_at: "2026-12-15T01:00:00Z" }, TZ, "12h", NOW),
    "This offer starts 15 Dec at 9:00 AM.",
  );
});

test("form values round-trip through the studio zone", () => {
  assert.equal(localInputToIso("2026-12-15T09:00", TZ), "2026-12-15T01:00:00.000Z");
  assert.equal(isoToLocalInput("2026-12-15T01:00:00.000Z", TZ), "2026-12-15T09:00");
  assert.equal(localInputToIso("", TZ), null);
  assert.equal(localInputToIso("not a date", TZ), null);
  assert.equal(isoToLocalInput(null, TZ), "");
  // A zone with daylight saving keeps the wall clock across the change.
  const ny = "America/New_York";
  assert.equal(localInputToIso("2026-07-01T09:00", ny), "2026-07-01T13:00:00.000Z");
  assert.equal(localInputToIso("2026-12-01T09:00", ny), "2026-12-01T14:00:00.000Z");
  assert.equal(isoToLocalInput("2026-07-01T13:00:00.000Z", ny), "2026-07-01T09:00");
});
