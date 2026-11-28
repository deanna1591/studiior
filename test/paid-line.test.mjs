import { test } from "node:test";
import assert from "node:assert/strict";
import { creditToUse, amountToCollect, paidLine, receiptAmounts } from "../lib/paid-line.mjs";

test("credit defaults to the lesser of the balance and the price", () => {
  assert.equal(creditToUse(100000, 143900), 100000);
  assert.equal(creditToUse(200000, 143900), 143900);
  assert.equal(creditToUse(0, 143900), 0);
});
test("an edited credit never exceeds the balance or the price, never below 0", () => {
  assert.equal(creditToUse(100000, 143900, 50000), 50000);
  assert.equal(creditToUse(100000, 143900, 150000), 100000);
  assert.equal(creditToUse(200000, 143900, 999999), 143900);
  assert.equal(creditToUse(100000, 143900, -5), 0);
});
test("amount to collect is the price less the credit", () => {
  assert.equal(amountToCollect(143900, 100000), 43900);
  assert.equal(amountToCollect(143900, 143900), 0);
  assert.equal(amountToCollect(50000, 0), 50000);
  assert.equal(amountToCollect(50000, 60000), 0);
});
test("paid line: GCash plus credit plus a sale (the Mari Vargas case)", () => {
  assert.equal(paidLine({ amountCents: 43900, currency: "PHP", method: "gcash", provider: "manual",
    creditCents: 100000, discountCents: 36000, listCents: 179900 }),
    "Paid ₱439 by GCash, with ₱1,000 credit and 20% off (₱360)");
});
test("paid line: cash only, online, code", () => {
  assert.equal(paidLine({ amountCents: 150000, currency: "PHP", method: "cash", provider: "manual" }), "Paid ₱1,500 in cash");
  assert.equal(paidLine({ amountCents: 150000, currency: "PHP", provider: "xendit" }), "Paid ₱1,500 online");
  assert.equal(paidLine({ amountCents: 120000, currency: "PHP", provider: "xendit", discountCents: 30000, listCents: 150000, code: "XMAS20" }),
    "Paid ₱1,200 online, with code XMAS20 (₱300 off)");
});
test("paid line: full credit, 100% code, nothing", () => {
  assert.equal(paidLine({ amountCents: 50000, currency: "PHP", source: "credit", creditCents: 50000 }), "Paid with ₱500 credit");
  assert.equal(paidLine({ amountCents: 0, currency: "PHP", provider: "manual", source: "credit", discountCents: 179900, listCents: 179900, code: "FREE100" }),
    "Free with code FREE100 (₱1,799 off)");
  assert.equal(paidLine({ amountCents: 0, currency: "PHP" }), "No charge");
});
test("receipt amounts: partial credit and full credit", () => {
  assert.deepEqual(receiptAmounts({ amountCents: 43900, creditCents: 100000, discountCents: 36000 }), { gross: 179900, credit: 100000, paid: 43900 });
  assert.deepEqual(receiptAmounts({ amountCents: 50000, creditCents: 50000, source: "credit" }), { gross: 50000, credit: 50000, paid: 0 });
});
test("no em dash in any line", () => {
  const s = paidLine({ amountCents: 43900, currency: "PHP", method: "gcash", creditCents: 100000, discountCents: 36000, listCents: 179900 });
  assert.ok(!s.includes("—"));
});
