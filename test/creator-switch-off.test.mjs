import test from "node:test";
import assert from "node:assert/strict";
import {
  SWITCH_OFF_WARNING, SWITCH_OFF_CONFIRM_LABEL, SWITCH_OFF_KEEP_LABEL, creatorSwitchOutcome,
} from "../lib/creator-switch-off.mjs";

test("the warning and its two buttons read as Decision 134 (k) records them", () => {
  assert.equal(SWITCH_OFF_WARNING, "This class has no bookings. Switching off the creator session cancels it now.");
  assert.equal(SWITCH_OFF_CONFIRM_LABEL, "Cancel the class");
  assert.equal(SWITCH_OFF_KEEP_LABEL, "Keep it as a creator session");
});

test("the database asking first becomes the warning, not a success", () => {
  const r = creatorSwitchOutcome({ ok: false, reason: "confirm_cancel", occurrence_id: "x" }, false);
  assert.deepEqual(r, { ok: false, confirm: true, cancelled: false, message: SWITCH_OFF_WARNING });
});

test("a confirmed switch-off that cancels says so", () => {
  const r = creatorSwitchOutcome({ ok: true, creator_campaign_id: null, decided: "cancelled" }, false);
  assert.equal(r.ok, true);
  assert.equal(r.cancelled, true);
  assert.equal(r.confirm, false);
  assert.match(r.message, /no bookings, so it is cancelled\.$/);
});

test("an ordinary switch-off, and one decided back to undecided, read as before", () => {
  assert.equal(creatorSwitchOutcome({ ok: true, creator_campaign_id: null }, false).message, "Back to an ordinary class.");
  const u = creatorSwitchOutcome({ ok: true, creator_campaign_id: null, decided: "undecided" }, false);
  assert.deepEqual(u, { ok: true, confirm: false, cancelled: false, message: "Back to an ordinary class." });
});

test("switching on reads as before and never asks", () => {
  const r = creatorSwitchOutcome({ ok: true, creator_campaign_id: "c" }, true);
  assert.deepEqual(r, { ok: true, confirm: false, cancelled: false, message: "This class is now a creator session." });
});

test("another refusal or an empty answer never reads as a warning", () => {
  assert.equal(creatorSwitchOutcome({ ok: false, reason: "other" }, false).confirm, false);
  assert.equal(creatorSwitchOutcome({ ok: false, reason: "other" }, false).ok, false);
  assert.equal(creatorSwitchOutcome(null, false).message, "Back to an ordinary class.");
});
