// Decision 124: a member changes, cancels or freezes a recurring membership.
//
// The pure half: the words on every screen and the date arithmetic for the
// "How you'll be charged" box, so the screens and node --test
// (test/plan-change.test.mjs) say exactly the same thing. The database decides
// what is allowed (plan_change_run); this only describes it.

const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

export const REASON_CHIPS = [
  "Too pricey",
  "Not coming enough",
  "Schedule doesn't fit",
  "Moving or travelling",
  "Injury or rest",
  "Other",
];

/** A DATE (YYYY-MM-DD) read as written, never through a timezone. */
function parts(iso) {
  const [y, m, d] = String(iso).slice(0, 10).split("-").map(Number);
  return { y, m, d, dow: new Date(Date.UTC(y, m - 1, d)).getUTCDay() };
}

/** Whole days from a to b (both DATEs). */
export function daysBetween(a, b) {
  const pa = parts(a), pb = parts(b);
  return Math.round((Date.UTC(pb.y, pb.m - 1, pb.d) - Date.UTC(pa.y, pa.m - 1, pa.d)) / 864e5);
}

export function addDaysIso(iso, n) {
  const p = parts(iso);
  const t = new Date(Date.UTC(p.y, p.m - 1, p.d + n));
  return t.toISOString().slice(0, 10);
}

/** "25 Dec", or "30 Jan 2027" when the year differs from today's. */
export function shortDay(iso, todayIso) {
  if (!iso) return "";
  const p = parts(iso);
  const thisYear = todayIso ? parts(todayIso).y : p.y;
  return `${p.d} ${MONTHS[p.m - 1]}${p.y !== thisYear ? ` ${p.y}` : ""}`;
}

/** "Mon 4 Jan 2027", always with the year. */
export function longDay(iso) {
  if (!iso) return "";
  const p = parts(iso);
  return `${DAYS[p.dow]} ${p.d} ${MONTHS[p.m - 1]} ${p.y}`;
}

/** "month", "week" or the plan's interval word. */
export function periodWord(interval) {
  return interval || "period";
}

/**
 * The "How you'll be charged" box. start and ret are DATEs (ret is the day they
 * come back); renewsOn is today's renewal date. The renewal moves by the freeze
 * length, which is what plan_change_run does.
 */
export function chargeNote({ start, ret, renewsOn, price, todayIso }) {
  const len = daysBetween(start, ret);
  const paidLeft = Math.max(0, daysBetween(start, renewsOn));
  const newRenew = addDaysIso(renewsOn, len);
  return {
    days: len,
    paidLeft,
    newRenewsOn: newRenew,
    lines: [
      "Nothing is charged while you're frozen.",
      `You have ${paidLeft} paid day${paidLeft === 1 ? "" : "s"} left. They pause on ${shortDay(start, todayIso)} and pick up again on ${shortDay(ret, todayIso)}.`,
      `Your renewal moves from ${shortDay(renewsOn, todayIso)} to ${shortDay(newRenew, todayIso)}. You'll renew at ${price} then.`,
    ],
  };
}

/** Whether a return date is allowed, with the sentence when it is not. */
export function freezeProblem({ start, ret, maxDays, earliest, latest, nextAllowed }) {
  if (!start || start < earliest || start > latest) return "Pick a start date within the next 14 days.";
  if (nextAllowed && start < nextAllowed) return `You can freeze again from ${shortDay(nextAllowed, earliest)}.`;
  if (!ret || ret <= start) return "Pick a return date after the start.";
  if (daysBetween(start, ret) > maxDays) return `A freeze can be up to ${maxDays} days.`;
  return null;
}

/** Decision 124 scope: the button and the freeze only ever show for these. */
export function planChangeEligible({ planType, complimentary, privatePack, status }) {
  return planType === "recurring" && !complimentary && !privatePack
    && ["active", "past_due", "frozen"].includes(status);
}

/** The sentences, so the screens never type their own. */
export function cancelledLine(endIso, todayIso) {
  return `Your plan stops on ${shortDay(endIso, todayIso)}. Keep booking until then. You won't be asked to renew, and nothing else is charged.`;
}
export function endsAsAskedLine(endIso, todayIso) {
  return `Ends ${shortDay(endIso, todayIso)}, as you asked.`;
}
export function switchLine(startIso, planName, todayIso) {
  return `Your new plan starts ${shortDay(startIso, todayIso)}, when ${planName} ends. You pay for it then.`;
}
export function frozenLine(retIso) {
  return `Frozen until ${longDay(retIso)}. You can book classes from ${shortDay(retIso)}.`;
}
export function foundingLine(cap) {
  return cap ? `Founding places don't come back. Only ${cap} will ever be sold. If you cancel, you can't rejoin at the founding price.` : null;
}

/** A refusal reason from plan_change_run, as a sentence. */
export const REFUSALS = {
  not_eligible: "This plan can't be changed here. Ask the studio.",
  already_cancelling: "You've already asked to stop this plan.",
  not_cancelling: "This plan isn't set to stop.",
  plan_not_available: "That plan isn't available to switch to.",
  not_switching: "There's no switch to undo.",
  no_period: "This plan has no end date to change it at. Ask the studio.",
  freeze_not_allowed: "This plan can't be frozen.",
  not_active: "Only an active plan can be frozen. Ask the studio.",
  cancelling: "Keep your plan first, then freeze it.",
  already_frozen: "Your plan already has a freeze.",
  start_window: "Pick a start date within the next 14 days.",
  return_before_start: "Pick a return date after the start.",
  too_long: "That freeze is longer than this plan allows.",
  freeze_recent: "You can freeze once every 6 months.",
  after_renewal: "A freeze has to start before your renewal date.",
  not_frozen: "Your plan isn't frozen.",
  no_free_class_offer: "That offer isn't available on this plan.",
  already_accepted: "You've already got your free class.",
};
export function refusalSentence(reason) {
  return REFUSALS[reason] || "That didn't work. Please try again.";
}
