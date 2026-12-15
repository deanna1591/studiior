// Decision 103 (q): the staff sheet books with the member's credit and asks
// nothing; without it, the due / studio / waive choice is shown and sent.
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { creditLine, feeFields, freeFeeState } from "../lib/free-fee.mjs";

const src = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const SHEET = src("components/staff/book-member.tsx");
const MIG = src("supabase/migrations/20260834410000_decision103q_staff_sheet_credit.sql");

test("covered by credit: the line, no choice, nothing about a choice sent", () => {
  for (const kind of ["free_first", "free_first_override"]) {
    const s = freeFeeState(kind, { required: true, credit_covers: true });
    assert.deepEqual(s, { creditCovers: true, feeChoice: false }, kind);
    assert.deepEqual(feeFields({ ...s, isInstructor: false, feeMode: "due", feeNote: "x" }), {});
  }
  assert.equal(creditLine("₱500"), "Their ₱500 credit covers the reservation.");
});

test("not covered: the choice is shown and always sent", () => {
  for (const kind of ["free_first", "free_first_override"]) {
    const s = freeFeeState(kind, { required: true, credit_covers: false });
    assert.deepEqual(s, { creditCovers: false, feeChoice: true }, kind);
    for (const feeMode of ["due", "studio", "waive"]) {
      assert.equal(feeFields({ ...s, isInstructor: false, feeMode, feeNote: "" }).fee_choice, feeMode);
    }
    assert.deepEqual(feeFields({ ...s, isInstructor: false, feeMode: "waive", feeNote: " owner " }), { fee_choice: "waive", fee_note: "owner" });
    assert.deepEqual(feeFields({ ...s, isInstructor: false, feeMode: "due", feeNote: "owner" }), { fee_choice: "due" });
    assert.deepEqual(feeFields({ ...s, isInstructor: true, feeMode: "waive", feeNote: "x" }), { fee_choice: "due" });
  }
});

test("no fee owed, terms not read yet, or another way to pay: neither", () => {
  const none = { creditCovers: false, feeChoice: false };
  assert.deepEqual(freeFeeState("free_first", { required: false, credit_covers: false }), none);
  assert.deepEqual(freeFeeState("free_first", null), none);
  assert.deepEqual(freeFeeState(undefined, { required: true, credit_covers: true }), none);
  for (const k of ["plan", "drop_in_paid", "drop_in_later", "complimentary"]) {
    assert.deepEqual(freeFeeState(k, { required: true, credit_covers: true }), none, k);
  }
});

test("the sheet and the server use the rule", () => {
  assert.ok(SHEET.includes("const { creditCovers, feeChoice } = freeFeeState(chosen?.kind, terms);"));
  assert.ok(SHEET.includes("Object.assign(source, feeFields({ feeChoice, isInstructor, feeMode, feeNote }));"));
  assert.ok(SHEET.includes("{creditCovers && terms && (") && SHEET.includes("{feeChoice && terms && ("));
  const check = MIG.slice(MIG.indexOf("-- Refuse before any write"), MIG.indexOf("'fee_choice_required'"));
  assert.match(check, /and reservation_credit_available\(v_occ\.studio_id, v_member\.id\)\s+< coalesce\(v_set\.free_first_reservation_fee_cents, 0\)/);
});
