// Decision 106 (b): the groups under "Members to act on", and the words of
// "Classes members want more of". Pure, so node can test them. Who is in a
// group, who may be emailed and which class fits are all decided in SQL.
import { DOW_LONG } from "./demand.mjs";
import { planDate, typeWords } from "./class-plan.mjs";

/** `who` picks the words for the readers, `offer` the plans they can buy: someone who had a plan is not sent the Intro Offer. */
export const GROUPS = {
  often: { title: "Booked often, not lately", who: "lapsed", offer: "lapsed", ask: "Ask regulars who have not booked lately to come back to class" },
  unconverted: { title: "Free class, not yet converted", who: "free_only", offer: "free_only", ask: "Ask people who came for a free class to come back and choose a plan" },
  drifting: { title: "Drifting", who: "drifting", offer: "lapsed", ask: "Ask members who come less often to book their next class" },
  at_risk: { title: "At risk", who: "lapsed", offer: "lapsed", ask: "Ask members who have stopped coming to book a class again" },
  expiring: { title: "Expiring this week", who: "expiring", offer: "expiring", ask: "Ask members whose plan ends this week to choose their next one" },
  lapsed: { title: "Lapsed this month", who: "expired", offer: "expired", ask: "Ask people whose plan has ended to come back" },
  // Its own page (149 (b)), not one of the groups on Retention.
  ending: { title: "Plans ending soon", who: "expiring", offer: "expiring", ask: "Ask members whose plan ends soon to choose their next one now" },
};
export const GROUP_KEYS = Object.keys(GROUPS);
/** The action the draft writer is given for a group. */
export const groupAction = (key) => ({ title: GROUPS[key].ask, do_it: { kind: "email", audience: GROUPS[key].who } });

const people = (n) => `${n} ${n === 1 ? "person" : "people"}`;
/** "12 people will get this." and why the others will not, grouped by reason. */
export function recipients(list) {
  const to = (list ?? []).filter((p) => !p.reason), out = (list ?? []).filter((p) => p.reason);
  const by = {};
  for (const p of out) (by[p.reason] ??= []).push(p);
  return {
    to, out,
    line: to.length ? `${people(to.length)} will get this.` : "Nobody ticked can be sent this.",
    reasons: Object.entries(by).sort((a, b) => b[1].length - a[1].length || a[0].localeCompare(b[0])).map(([reason, who]) => ({ reason, who })),
  };
}

/** "19:00" as "7:00 PM" where the studio reads it that way. */
export function wallTime(hm, format = "24h") {
  if (format !== "12h") return hm;
  const [h, m] = hm.split(":").map(Number);
  return `${h % 12 || 12}:${String(m).padStart(2, "0")} ${h < 12 ? "AM" : "PM"}`;
}
/** "Monday 19:00 Reformer Flow". */
export const extraTitle = (r, format) => `${DOW_LONG[r.dow]} ${wallTime(r.slot_time, format)} ${typeWords(r.class_name)}`;
/** The evidence behind the row. */
export function extraWhy(r) {
  return `Full in ${r.weeks_full} of the last ${r.weeks_counted} weeks, last on ${planDate(r.last_full)}. `
    + (r.waited > 0 ? `${people(r.waited)} joined the waitlist.` : "Nobody joined the waitlist.");
}
/** The class it suggests, and what it does to the week. */
export function extraIdea(r, format) {
  const s = r.suggestion;
  if (!s) return "No free time with an available coach in the studio's usual hours.";
  return `Suggested: ${s.day_name} ${wallTime(s.time, format)} ${typeWords(r.class_name)} with ${s.coach}, from ${planDate(s.date)}. That week goes from ${s.week_classes} to ${s.week_classes + 1} classes.`;
}
/** Said when Core is chosen in the sheet. */
export function coreNote(s) {
  const n = s.core_held + 1;
  return `${s.coach} would hold ${n} core ${n === 1 ? "class" : "classes"} that week, budget ${s.core_budget}.`;
}
