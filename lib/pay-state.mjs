// Decision 141: coaches no longer confirm classes for pay. A class pay line is
// confirmed, pending (the class is not finished, or is about to be confirmed),
// or a "Check this class" item for the manager. One place for the wording.

export const CHECK_HEADING = "Check this class";
export const RAN_LABEL = "It ran, pay the coach";
export const NOT_RUN_LABEL = "It did not run";
export const DID_NOT_TEACH_LABEL = "Did not teach";
export const PENDING_LABEL = "Pending, class not finished";

/** "Taught by Kai". */
export function taughtByLabel(name) {
  const n = String(name ?? "").trim();
  return n ? `Taught by ${n}` : "Taught by another coach";
}

/** The small note under a class line's amount; null when it is confirmed. */
export function payLineNote(state, audience) {
  if (state === "pending") return PENDING_LABEL;
  if (state === "ready") return "Being confirmed";
  if (state === "check") return audience === "coach" ? "The studio is checking this class" : CHECK_HEADING;
  return null;
}

/** The Pay page banner; null when there is nothing to check. */
export function checkCountLine(n) {
  const c = Number(n) || 0;
  if (c <= 0) return null;
  return `${c} class${c === 1 ? "" : "es"} to check: nobody was checked in. A period cannot close until each one is settled.`;
}

/** The line above a statement when some class pay is not confirmed yet. */
export function unconfirmedLine(amount, count) {
  if (!(Number(count) > 0)) return null;
  return `${amount} not confirmed yet (${count} class${Number(count) === 1 ? "" : "es"} not finished or being checked).`;
}

/** The CSV's Pay status column. */
export function csvPayStatus(state) {
  if (state === "check") return CHECK_HEADING;
  if (state === "pending" || state === "ready") return "Pending";
  return "Confirmed";
}
