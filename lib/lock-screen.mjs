// Audit wording fixes, 7 Dec (8): the push preview's lock screen shows today's
// date and the time now, in the studio's time zone, the way a phone shows them
// ("Monday 7 December", "9:41"). Pure, node-tested.
export function lockScreen(now, timeZone) {
  const d = now instanceof Date ? now : new Date(now);
  const date = new Intl.DateTimeFormat("en-GB", { timeZone, weekday: "long", day: "numeric", month: "long" }).format(d);
  const parts = new Intl.DateTimeFormat("en-US", { timeZone, hour: "numeric", minute: "2-digit", hour12: true }).formatToParts(d);
  const time = parts.filter((p) => p.type === "hour" || p.type === "minute" || p.type === "literal")
    .map((p) => p.value).join("").trim();
  return { date: date.replace(",", ""), time };
}
