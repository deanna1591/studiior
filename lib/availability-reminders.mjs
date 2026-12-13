// Decision 140. Pure helpers for the availability reminders: the staff page's
// status words, the button and toast sentences, and the coach form link.
//
// No Next imports on purpose: this runs under `node --test`
// (test/availability-reminders.test.mjs) as well as in the pages.

// Part 4 and part 8: the status the staff list shows for each coach.
export const STATUS_LABEL = {
  none: "Not started",
  draft: "Draft",
  submitted: "Sent",
  changes_requested: "Changes requested",
  approved: "Approved",
  pattern: "On file (weekly pattern)",
};

export function statusLabel(state) {
  return STATUS_LABEL[state] ?? STATUS_LABEL.none;
}

// Part 12: said only while reminders are running for the month.
export const REMINDER_SENTENCE =
  "Reminders go out 3 days before, on the due date and for 5 days after.";

export function coachWord(n) {
  return n === 1 ? "coach" : "coaches";
}

// Part 1: the button shows how many will receive it before sending.
export function remindLabel(n) {
  return `Remind coaches (${Number(n) || 0})`;
}

export function remindConfirm(n, month) {
  return `Send a reminder to ${n} ${coachWord(n)} to send their ${month} availability?`;
}

export function remindToast(n) {
  const k = Number(n) || 0;
  return k === 0 ? "Nobody to remind today." : `Reminder sent to ${k} ${coachWord(k)}.`;
}

// A month is the 1st of it, YYYY-MM-01. Anything else is not a month.
export function validPeriod(p) {
  return typeof p === "string" && /^\d{4}-(0[1-9]|1[0-2])-01$/.test(p);
}

// Part 10: the coach form for a month, as a path on the member host. The
// reminder email, the push and the staff page's "Copy link" all carry the month.
export function coachFormPath(period) {
  return validPeriod(period) ? `/instructor/availability?p=${period}` : "/instructor/availability";
}

// The second line under a coach's name: the date of the status, then the last
// reminder. `fmt` turns an ISO instant into the studio's short date.
export function statusDetail(coach, fmt) {
  const parts = [];
  if (coach?.state_at) parts.push(fmt(coach.state_at));
  if (coach?.last_reminded_at) parts.push(`Last reminded ${fmt(coach.last_reminded_at)}`);
  if (coach && coach.has_login === false) parts.push("no login, so no reminder can reach them");
  return parts.join(" · ");
}
