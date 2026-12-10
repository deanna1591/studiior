import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { friendFeeDue, friendSeatLive, friendPanelShown, friendInvitePanel, friendResendMessage } from "../lib/friend-invite-panel.mjs";
import { reservationChip } from "../lib/reservation-chip.mjs";
import { formatMoney } from "../lib/format-money.mjs";

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), "utf8");
const NOW = Date.parse("2026-12-10T02:00:00Z");
const later = "2026-12-12T02:00:00Z", earlier = "2026-12-09T02:00:00Z";
const base = { first: "Bea", host: "Ana", className: "Reformer Flow", dateLabel: "12 December" };

test("Decision 90 (d): the story, the account line and the title", () => {
  const p = friendInvitePanel({ ...base, hasAccount: false, feeText: "Due by 10:00 PM Fri 11 Dec", seatLive: true, feeDue: true });
  assert.equal(p.title, "Friend invite");
  assert.equal(p.story, "Bea was brought by Ana to Reformer Flow on 12 December.");
  assert.equal(p.account, "Has not set up an account yet");
  assert.equal(p.fee, "Due by 10:00 PM Fri 11 Dec");
  assert.equal(p.resendLabel, "Resend invite");
  const q = friendInvitePanel({ ...base, hasAccount: true, accountDateLabel: "10 December", seatLive: true, feeDue: true });
  assert.equal(q.account, "Account set up on 10 December");
  assert.equal(friendInvitePanel({ ...base, hasAccount: true, seatLive: true, feeDue: true }).account, "Account set up");
  assert.equal(friendInvitePanel({ hasAccount: false, seatLive: false, feeDue: false }).story, "This person was brought by a member to a class.");
});

test("(5): the fee words are the existing reservation chip, unchanged", () => {
  const chip = (state, extra = {}) => reservationChip({ state, feeCents: 50000, currency: "PHP", ...extra }, formatMoney)?.text ?? null;
  assert.equal(chip("paid"), "Paid ₱500");
  assert.equal(chip("covered"), "Credit covers");
  assert.equal(chip("at_studio"), "Pay ₱500 at studio");
  assert.equal(chip("waived"), "Fee waived");
  assert.equal(chip("due", { deadlineLabel: "10:00 PM Fri 11 Dec" }), "Due by 10:00 PM Fri 11 Dec");
  assert.equal(chip("due"), "Due");
  assert.equal(chip("not_asked"), "Not asked");
  assert.equal(chip(null), null);
  assert.match(read("app/staff/members/[id]/page.tsx"), /feeText: reservationChip\(/);
});

test("(2): the button shows only while the seat is live and the account is not set up or the fee is due", () => {
  const show = (hasAccount, seatLive, feeDue) => friendInvitePanel({ ...base, hasAccount, seatLive, feeDue }).showResend;
  assert.equal(show(false, true, true), true);
  assert.equal(show(false, true, false), true);
  assert.equal(show(true, true, true), true);
  assert.equal(show(true, true, false), false);
  assert.equal(show(false, false, true), false);
  assert.equal(show(true, false, true), false);
});

test("(7): a seat is live while held or booked and the class has not started", () => {
  const live = (status, classStatus, startsAt) => friendSeatLive({ status, classStatus, startsAt, now: NOW });
  assert.equal(live("booked", "scheduled", later), true);
  assert.equal(live("pending_payment", "scheduled", later), true);
  assert.equal(live("cancelled", "scheduled", later), false);
  assert.equal(live("attended", "scheduled", earlier), false);
  assert.equal(live("booked", "scheduled", earlier), false);
  assert.equal(live("booked", "cancelled", later), false);
  assert.equal(live("booked", "scheduled", null), false);
});

test("(9): where the panel shows", () => {
  const shown = (hasFriendSeat, hasAccount, seatLive, feeDue) => friendPanelShown({ hasFriendSeat, hasAccount, seatLive, feeDue });
  assert.equal(shown(false, false, false, false), false);
  assert.equal(shown(true, false, true, true), true);
  assert.equal(shown(true, false, false, false), true);   // the story stays, no button
  assert.equal(shown(true, true, true, true), true);
  assert.equal(shown(true, true, true, false), false);    // set up, nothing due: nothing extra
  assert.equal(shown(true, true, false, true), false);
});

test("the fee is due in two states only", () => {
  for (const s of ["due", "not_asked"]) assert.equal(friendFeeDue(s), true);
  for (const s of ["paid", "covered", "at_studio", "waived", null, undefined, ""]) assert.equal(friendFeeDue(s), false);
});

test("the toast and the refusal sentence", () => {
  assert.deepEqual(friendResendMessage({ ok: true, email: "bea@example.com" }), { ok: true, message: "Invite sent to bea@example.com." });
  assert.deepEqual(friendResendMessage({ ok: false, reason: "too_soon", message: "An invite was sent a few minutes ago. Try again shortly." }),
    { ok: false, message: "An invite was sent a few minutes ago. Try again shortly." });
  assert.equal(friendResendMessage(null).ok, false);
});

test("the page: friends get the new panel, old guests keep theirs, and nothing carries an em dash", () => {
  const page = read("app/staff/members/[id]/page.tsx");
  assert.match(page, /\{fsShown && fsPanel \? \(/);
  assert.match(page, /\) : isGuestBrought \? \(/);
  assert.match(page, /<ResendGuestInvite memberId=/);
  assert.match(page, /<ResendFriendInvite memberId=\{params\.id\} label=\{fsPanel\.resendLabel\} \/>/);
  assert.match(read("app/staff/members/actions.ts"), /rpc\("resend_friend_invite"/);
  const p = friendInvitePanel({ ...base, hasAccount: false, seatLive: true, feeDue: true });
  for (const t of [p.title, p.story, p.account, p.resendLabel, friendResendMessage({ ok: true, email: "x" }).message]) {
    assert.ok(!t.includes("—"), t);
  }
});
