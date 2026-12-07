// Audit wording fixes, 7 Dec (10): the member's notification settings say when
// class reminders come, from the studio's own setting ("12 hours before class").
// Pure, node-tested.
export function reminderHint(hours) {
  const h = Number(hours ?? 12);
  return `${h} ${h === 1 ? "hour" : "hours"} before class, so you do not forget.`;
}
