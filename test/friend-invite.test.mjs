import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { friendPlanName, friendCard, friendInviteStatus } from "../lib/friend-invite.mjs";

const card = (state, plan_name = "10-Class Pack") => friendCard({ enabled: true, state, available: state === "available" ? 1 : 0, plan_name });
const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");

test("a bracketed part at the end of a plan name is dropped, and only there", () => {
  assert.equal(friendPlanName("Founding Unlimited (Limited to the first 20 founding members only)"), "Founding Unlimited");
  assert.equal(friendPlanName("10-Class Pack"), "10-Class Pack");
  assert.equal(friendPlanName("Pack (6) Classes"), "Pack (6) Classes");
  assert.equal(friendPlanName("Trailing space (x) "), "Trailing space");
  assert.equal(friendPlanName("(Only brackets)"), "(Only brackets)");
  assert.equal(friendPlanName(null), "");
});

test("the three lines, word for word", () => {
  assert.deepEqual(card("available"), { open: true, line: "Bring a friend (1 left with your 10-Class Pack)" });
  assert.deepEqual(card("used", "Founding Unlimited (Limited to the first 20)"),
    { open: false, line: "Your friend invite for Founding Unlimited is used. Buy your next package to bring another friend." });
  assert.deepEqual(card("no_package", null), { open: false, line: "Bring a friend comes with a class pack or membership." });
});

test("no card when the studio does not offer it, or the sheet is an older copy", () => {
  assert.equal(friendCard({ enabled: false, state: "available", available: 1, plan_name: "X" }), null);
  assert.equal(friendCard(undefined), null);
});

test("the staff line", () => {
  const row = (o) => friendInviteStatus({ state: "available", friend_first: null, returned: 0, ...o });
  assert.equal(row({}), "Available");
  assert.equal(row({ returned: 1 }), "Available · returned once");
  assert.equal(row({ state: "used", friend_first: "Fia", returned: 2 }), "Used (Fia) · returned 2 times");
  assert.equal(row({ state: "held", friend_first: "Fia" }), "Held (Fia), fee not paid yet");
  assert.equal(row({ state: "ended", returned: 1 }), "Ended, not used · returned once");
});

test("the database refuses in the same words", () => {
  const sql = read("supabase/migrations/20260834220000_decision90b_friend_invites.sql");
  assert.ok(sql.includes("'Bring a friend comes with a class pack or membership.'"));
  assert.ok(sql.includes("' is used. Buy your next package to bring another friend.'"));
});

test("the class page and the checkout use the one card; the old line and the old guest call are gone", () => {
  assert.match(read("components/member/class-detail-body.tsx"), /<GuestInvite /);
  assert.match(read("app/member/checkout/[occurrenceId]/checkout-body.tsx"), /<GuestInvite /);
  assert.ok(!read("components/member/guest-invite.tsx").includes("You can bring one friend"));
  assert.ok(!read("app/member/actions.ts").includes("book_guest"));
});
