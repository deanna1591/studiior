// Decision 100 (c) (2): the Book button reads "Booking closed" inside the
// cut-off, "Book" outside it, and a cut-off of 0 shows nothing.
import { test } from "node:test";
import assert from "node:assert/strict";
import { bookingClosed, bookingClosedLine, BOOKING_CLOSED_LABEL } from "../lib/booking-closed.mjs";

const start = Date.UTC(2026, 11, 1, 3, 0); // 11:00 Manila
const min = 60000;

test("inside the cut-off it is closed, and says when it closed", () => {
  const r = bookingClosed({ startsMs: start, cutoffMin: 120, nowMs: start - 90 * min });
  assert.equal(r.closed, true);
  assert.equal(r.closesMs, start - 120 * min);
  assert.equal(bookingClosedLine("9:00 AM"), "Booking closed at 9:00 AM");
  assert.equal(BOOKING_CLOSED_LABEL, "Booking closed");
});

test("outside the cut-off it is open (the Book button)", () => {
  assert.equal(bookingClosed({ startsMs: start, cutoffMin: 120, nowMs: start - 121 * min }).closed, false);
});

test("the boundary minute is closed", () => {
  assert.equal(bookingClosed({ startsMs: start, cutoffMin: 120, nowMs: start - 120 * min }).closed, true);
});

test("a cut-off of 0 or none shows nothing", () => {
  for (const c of [0, null, undefined]) {
    assert.deepEqual(bookingClosed({ startsMs: start, cutoffMin: c, nowMs: start - min }), { closed: false, closesMs: null });
  }
});

test("after the start it is not this rule's business (the row is past)", () => {
  assert.equal(bookingClosed({ startsMs: start, cutoffMin: 120, nowMs: start + min }).closed, false);
});
