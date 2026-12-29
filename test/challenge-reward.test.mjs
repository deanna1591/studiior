// Decision 153: the reward wording shared by the staff and member screens.
import { test } from "node:test";
import assert from "node:assert/strict";
import { rewardWords, rewardDay, staffRewardStatus, memberRewardLine, rewardSummary } from "../lib/challenge-reward.mjs";

const R = { kind: "free_class", classes: 1, first_day: "2027-02-01", last_day: "2027-02-28" };

test("the reward in words", () => {
  assert.equal(rewardWords(1), "1 free class");
  assert.equal(rewardWords(3), "3 free classes");
  assert.equal(rewardWords(null), "1 free class");
});

test("a studio date is never shifted", () => {
  assert.equal(rewardDay("2027-02-01"), "Monday 1 February");
  assert.equal(rewardDay("2027-02-28"), "Sunday 28 February");
  assert.equal(rewardDay(null), "");
});

test("what staff see beside a finisher", () => {
  assert.equal(staffRewardStatus("waiting"), "Reward waiting");
  assert.equal(staffRewardStatus("given"), "Given");
  assert.equal(staffRewardStatus("used"), "Used");
  assert.equal(staffRewardStatus("expired"), "Expired");
  assert.equal(staffRewardStatus("taken_back"), "Taken back");
  assert.equal(staffRewardStatus("not_given"), "Not given, the dates have passed");
  assert.equal(staffRewardStatus(null), null);
});

test("what a member reads", () => {
  assert.equal(memberRewardLine({ ...R, state: null }, true), "Complete the challenge to earn it.");
  assert.equal(memberRewardLine({ ...R, state: null }, false), null);
  assert.equal(memberRewardLine({ ...R, state: "waiting" }, true), "Earned. It will be in your account on Monday 1 February.");
  assert.equal(memberRewardLine({ ...R, state: "given" }, false), "In your account. Use it by Sunday 28 February.");
  assert.equal(memberRewardLine({ ...R, state: "used" }, false), "Used.");
  assert.equal(memberRewardLine({ ...R, state: "expired" }, false), "Expired.");
  assert.equal(memberRewardLine(null, true), null);
  assert.equal(rewardSummary(R), "1 free class, to use from Monday 1 February until Sunday 28 February");
  assert.equal(rewardSummary(null), null);
});
