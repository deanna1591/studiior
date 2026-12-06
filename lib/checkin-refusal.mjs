// Decision 35 (d): one place that turns a refused check-in into a sentence.
// record_check_in and self_check_in now RETURN window and waiver refusals as
// reasons (so the checkin.refused audit row survives) instead of raising PT422;
// every caller reads the answer, never only the error. Pure, Node-tested
// (test/checkin-refusal.test.mjs).
//
// who: "desk" (the staff roster and the desk code), "coach" (the coach roster
// button and the coach QR scan), "self" (the member at the door).

export const SELF_SENTENCES = {
  not_found: "That booking no longer exists.",
  not_booked: "You're not booked into this class.",
  class_not_scheduled: "That class isn't running.",
  month_not_published: "That class isn't open for check-in yet.",
  window_closed: "Check-in isn't open for this class right now.",
  window: "Check-in isn't open for this class right now.",
  waiver: "Please sign the studio waiver in the app before checking in.",
  no_location: "Turn on location to check in, or check in with your instructor.",
  too_far: "You're too far from the studio to check in.",
  low_accuracy: "Your phone can't place you closely enough. Try again outside.",
  studio_has_no_location: "Self check-in isn't set up here. Check in with your instructor.",
};
export const SELF_FALLBACK = "You couldn't be checked in. Show your code at the desk.";

export const NOT_BOOKED = "They aren't booked into this class.";
export const NOT_RECORDED = "That could not be recorded.";
export const WAIVER = "They need to sign the studio waiver first.";

// The staff and coach sentence for a refusal. firstName: the scan names the member.
export function staffRefusal(res, firstName) {
  const reason = res?.reason ?? "";
  if (reason === "not_booked") return NOT_BOOKED;
  if (reason === "waiver") return firstName ? `${firstName} needs to sign the studio waiver first.` : WAIVER;
  // The window trigger's own sentence ("check-in opens 15 minutes before…"),
  // as the desk showed it when it was an error.
  if (reason === "window") return res?.message || NOT_RECORDED;
  return NOT_RECORDED;
}

export function selfRefusal(res) {
  return SELF_SENTENCES[res?.reason ?? ""] ?? SELF_FALLBACK;
}

// A refusal is an answer with ok false. A null answer is not a success either.
export function refused(res) {
  return !res || res.ok === false;
}
