// Decision 154 — the words of the flex rescue offer, in one place so the app,
// the move page and the staff screens cannot drift from the record.
// No em dashes. Nothing here is urgent unless it is true.

import { refusalSentence } from "./flex-rescue.mjs";

/** "{class} needs 2 more to run. We will decide on Thursday at 8:00 PM." */
export function offerHeadline({ class_name, n_more, decision_time } = {}) {
  const n = Math.max(Number(n_more ?? 0), 0);
  return `${class_name || "Your class"} needs ${n} more to run. We will decide on ${decision_time || "the day"}.`;
}

/** The line above the cards. */
export function optionsIntro({ count = 0, seat_words } = {}) {
  const which = count === 1 ? "this one" : "one of these";
  return `If you would rather be sure of a class, you can move to ${which}. Your ${seat_words || "credit"} moves with you and there is nothing to pay.`;
}

/** Said plainly when nothing can be offered. */
export function noOptionLine({ minimum, decision_time, seat_words } = {}) {
  return `There is no other class we can move you to around that time. If it does not reach ${minimum ?? "its minimum"}, we will cancel it on ${decision_time || "the day"} and your ${seat_words || "credit"} comes back to you.`;
}

/** The one real way to help when nothing can be offered. */
export function helpAction({ friend_available, friend_url, share_url } = {}) {
  return friend_available
    ? { kind: "friend", label: "Bring a friend", url: friend_url || "" }
    : { kind: "share", label: "Share this class", url: share_url || "" };
}

/** The class was cancelled under its minimum. */
export function cancelledHeadline({ class_name, seat_words } = {}) {
  return `${class_name || "Your class"} did not reach its minimum, so it is not running. Your ${seat_words || "credit or free class"} is back with you.`;
}
export function cancelledIntro(count = 0) {
  if (count <= 0) return "There is no class close to that time that we can be sure of. The schedule has the rest.";
  return count === 1 ? "This class will run:" : "These classes will run:";
}

/** A refused move, as a sentence the member reads. */
export function flexMoveRefusal(reason) {
  if (reason === "class_full") return "That class is full now. Here is what is still open.";
  if (reason === "not_offered") return "That class is no longer one we can move you to. Here is what is still open.";
  return refusalSentence(reason);
}

/** A card's second line: "Thu 31 Dec · 1:00 PM · with Ada". */
export function optionDetail({ day_label, time_label, coach_first } = {}) {
  return [day_label, time_label, coach_first ? `with ${coach_first}` : null].filter(Boolean).join(" · ");
}

/** Staff: the month's funnel, counts only. */
export function funnelLine({ sent = 0, opened = 0, moved = 0 } = {}) {
  return `Sent ${Number(sent) || 0} · Opened ${Number(opened) || 0} · Moved ${Number(moved) || 0}`;
}
export function savedLine(n = 0) {
  const k = Number(n) || 0;
  return `${k} ${k === 1 ? "booking" : "bookings"} saved by a move this month`;
}

/** Staff: the marks on a roster row. */
export function rosterMarks({ nudged, moved_from } = {}) {
  const out = [];
  if (moved_from) out.push(`Moved from ${moved_from}`);
  else if (nudged) out.push("Nudged");
  return out;
}
