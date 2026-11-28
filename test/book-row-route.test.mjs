import { test } from "node:test";
import assert from "node:assert/strict";
import { listBookRoute, needsPayOnline, PAY_ONLINE_LABEL } from "../lib/book-row-route.mjs";

test("covered member books in one tap, whatever desk pay says", () => {
  assert.equal(listBookRoute({ covered: true, deskPayAvailable: false }), "book");
  assert.equal(listBookRoute({ covered: true, atUnpaidCap: true }), "book");
});

test("uncovered under staff_only goes to checkout", () => {
  // member_bootstrap.desk_pay_available is false under staff_only
  assert.equal(listBookRoute({ covered: false, deskPayAvailable: false }), "checkout");
});

test("uncovered and desk-pay blocked goes to checkout", () => {
  assert.equal(listBookRoute({ covered: false, deskPayAvailable: false, atUnpaidCap: false }), "checkout");
});

test("uncovered at the unpaid cap goes to checkout", () => {
  assert.equal(listBookRoute({ covered: false, deskPayAvailable: true, atUnpaidCap: true }), "checkout");
});

test("uncovered under earned with desk pay available books as today", () => {
  assert.equal(listBookRoute({ covered: false, deskPayAvailable: true, atUnpaidCap: false }), "book");
});

test("a free first class row stays Book free", () => {
  assert.equal(listBookRoute({ freeRow: true, covered: false, deskPayAvailable: false }), "free");
});

test("the pay-online refusals offer the checkout", () => {
  for (const r of ["pay_online", "desk_pay_blocked", "pay_first"]) assert.equal(needsPayOnline(r), true);
  for (const r of ["class_full", "past_booking_cutoff", null, undefined, ""]) assert.equal(needsPayOnline(r), false);
  assert.equal(PAY_ONLINE_LABEL, "Pay online");
  assert.ok(!PAY_ONLINE_LABEL.includes("—"));
});
