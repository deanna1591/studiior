import test from "node:test";
import assert from "node:assert/strict";
import {
  offerHeadline, optionsIntro, noOptionLine, helpAction, cancelledIntro, cancelledHeadline,
  flexMoveRefusal, optionDetail, funnelLine, savedLine, rosterMarks,
} from "../lib/flex-nudge.mjs";

test("the offer says how many more and when it is decided", () => {
  assert.equal(offerHeadline({ class_name: "Reformer Flow", n_more: 2, decision_time: "Thursday at 8:00 PM" }),
    "Reformer Flow needs 2 more to run. We will decide on Thursday at 8:00 PM.");
});

test("one option reads as one, several as several", () => {
  assert.match(optionsIntro({ count: 1, seat_words: "credit" }), /move to this one\. Your credit moves with you/);
  assert.match(optionsIntro({ count: 3, seat_words: "free class" }), /move to one of these\. Your free class moves with you/);
});

test("nothing to offer is said plainly with one real way to help", () => {
  const line = noOptionLine({ minimum: 2, decision_time: "Thursday at 8:00 PM", seat_words: "credit" });
  assert.equal(line, "There is no other class we can move you to around that time. If it does not reach 2, we will cancel it on Thursday at 8:00 PM and your credit comes back to you.");
  assert.deepEqual(helpAction({ friend_available: true, friend_url: "https://x/class/1" }), { kind: "friend", label: "Bring a friend", url: "https://x/class/1" });
  assert.equal(helpAction({ friend_available: false, share_url: "https://x/class/1" }).label, "Share this class");
});

test("the cancelled class wording", () => {
  assert.equal(cancelledIntro(1), "This class will run:");
  assert.equal(cancelledIntro(3), "These classes will run:");
  assert.match(cancelledIntro(0), /schedule/);
  assert.match(cancelledHeadline({ class_name: "Reformer Flow" }), /^Reformer Flow did not reach its minimum/);
  assert.match(cancelledHeadline({ class_name: "Reformer Flow", seat_words: "free class" }), /Your free class is back with you\.$/);
});

test("a lost spot is told and points at what is open", () => {
  assert.equal(flexMoveRefusal("class_full"), "That class is full now. Here is what is still open.");
  assert.match(flexMoveRefusal("not_offered"), /no longer one we can move you to/);
  assert.equal(flexMoveRefusal("booking_not_live"), "This booking can't be moved.");
});

test("staff lines carry counts only", () => {
  assert.equal(funnelLine({ sent: 12, opened: 7, moved: 3 }), "Sent 12 · Opened 7 · Moved 3");
  assert.equal(funnelLine(), "Sent 0 · Opened 0 · Moved 0");
  assert.equal(savedLine(1), "1 booking saved by a move this month");
  assert.equal(savedLine(4), "4 bookings saved by a move this month");
  assert.deepEqual(rosterMarks({ nudged: true }), ["Nudged"]);
  assert.deepEqual(rosterMarks({ nudged: true, moved_from: "Reformer Flow, Thursday 31 December 12:00 PM" }),
    ["Moved from Reformer Flow, Thursday 31 December 12:00 PM"]);
  assert.deepEqual(rosterMarks({}), []);
});

test("no em dashes, no made-up urgency", () => {
  const all = [offerHeadline({}), optionsIntro({}), noOptionLine({}), cancelledIntro(0), cancelledHeadline({}),
    flexMoveRefusal("class_full"), funnelLine(), savedLine(0), optionDetail({ day_label: "Thu", time_label: "1:00 PM", coach_first: "Ada" })].join(" ");
  assert.ok(!all.includes("—"));
  assert.ok(!/no pressure|hurry|last chance|only \d+ left/i.test(all));
});
