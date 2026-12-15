// Decision 147: the words of the class plan on the Growth page. Pure, so node
// can test them (test/class-plan.test.mjs). Every figure is worked out in SQL
// (class_plan); this only says them.
import { DOW_LONG, hourLabel } from "./demand.mjs";

export const PLAN_LABEL = {
  earning: "Earning",
  even: "Breaking even",
  losing: "Losing",
  idle: "No cost, no income",
  early: "Not enough weeks yet",
};

const plural = (n, one, many) => `${n} ${n === 1 ? one : many}`;

/** "REFORMER FLOW" reads as "Reformer Flow". */
export function typeWords(name) {
  return String(name ?? "").toLowerCase().replace(/(^|\s)\S/g, (c) => c.toUpperCase());
}

/** "Thursday 5 PM Reformer Sculpt". */
export function planSlot(slot, format = "12h") {
  return `${DOW_LONG[slot?.dow] ?? ""} ${hourLabel(slot?.hr, format)} ${typeWords(slot?.type_name)}`.trim();
}

/** "2026-12-22" as "22 Dec". A plain date, read in UTC so it stays that day. */
export function planDate(d) {
  if (!d) return "";
  return new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone: "UTC" }).format(new Date(`${d}T00:00:00Z`));
}

/** What the tap does, in one line. */
export function moveTitle(m, format = "12h") {
  if (m.kind === "swap") return `Make ${planSlot(m.a, format)} flex, and ${planSlot(m.b, format)} core`;
  if (m.kind === "move") return `Move ${planSlot(m.a, format)} to ${DOW_LONG[m.b.dow]} ${hourLabel(m.b.hr, format)}`;
  return `Change ${planSlot(m.a, format)} to ${typeWords(m.b.type_name)}`;
}

function history(s) {
  const some = s.n_weeks - s.empty_weeks;
  if (some <= 0) return `had nobody booked in the last ${s.n_weeks} weeks`;
  const free = s.free_seats > 0 ? `, ${s.free_seats} of the seats used free` : "";
  return `had bookings in ${some} of the last ${s.n_weeks} weeks (${plural(s.booked, "booking", "bookings")}${free})`;
}

/** Why, with the weeks behind it. */
export function moveReason(m, { money = (c) => String(c), format = "12h", holding = 0 } = {}) {
  const a = `${planSlot(m.a, format)} ${history(m.a)}`;
  if (m.kind === "swap") {
    const fee = holding > 0 ? ` An empty core class still pays the coach ${money(holding)}; an empty flex class pays nothing.` : "";
    return `${a}. ${planSlot(m.b, format)} ${history({ ...m.b, n_weeks: m.a.n_weeks })}.${fee}`;
  }
  const ran = `${plural(m.b.window_ran, "class", "classes")} ran there in that time with ${plural(m.b.window_seats, "seat", "seats")} used`;
  if (m.kind === "move") return `${a}. ${DOW_LONG[m.b.dow]}s around ${hourLabel(m.b.hr, format)} do better: ${ran}. The room and the coach are free.`;
  return `${a}. ${typeWords(m.b.type_name)} does better at that time of the week: ${ran}.`;
}

/** Which classes, and that the week stays the same size. */
export function moveScope(m, from = null) {
  const dates = (m.dates ?? []).filter((d) => !from || d >= from);
  if (dates.length === 0) return "No classes to change after that date.";
  const span = dates.length === 1 ? planDate(dates[0]) : `${planDate(dates[0])} to ${planDate(dates[dates.length - 1])}`;
  return `Changes ${plural(dates.length, "week", "weeks")}, ${span}. The number of classes and core classes a week stays the same.`;
}

/** Who hears about it. */
export function moveTells(m) {
  if (m.kind === "swap") return "Bookings stay. Members booked on the class that becomes flex are told, and so are both coaches.";
  if (m.kind === "move") return "Starts from the first week with nobody booked. The coach is told.";
  return "Starts from the first week with nobody booked, so no member is affected.";
}

export function moveButton(m) {
  return m.kind === "swap" ? "Swap them" : m.kind === "move" ? "Move it" : "Change it";
}

/** "Made Thursday 5 PM Reformer Sculpt flex, and Tuesday 11 AM Reformer Sculpt core, 6 weeks from 5 Jan, Deanna". */
export function planDone(d, format = "12h") {
  const t = moveTitle(d, format).replace(/^Make /, "Made ").replace(/^Move /, "Moved ").replace(/^Change /, "Changed ");
  return `${t}, ${plural(Number(d.count ?? 0), "week", "weeks")} from ${planDate(d.first)}${d.who ? `, ${d.who}` : ""}`;
}

/** "3 ran of 8, 8 seats, 8 free". */
export function slotLine(s) {
  if (s.costed === 0) return `${s.sched} scheduled, none ran`;
  const parts = [`${s.ran} of ${s.sched} ran`, plural(s.seats, "seat", "seats")];
  if (s.free_seats > 0) parts.push(`${s.free_seats} free`);
  if (s.new_people > 0) parts.push(`brings new people: ${s.new_people}`);
  return parts.join(", ");
}

/** "About 110 classes a week, 11 of them core." from the coming weeks. */
export function comingLine(weeks) {
  const full = (weeks ?? []).map((w) => ({ n: Number(w.classes), c: Number(w.core) }));
  if (!full.length) return null;
  const mid = (k) => full.map((w) => w[k]).sort((x, y) => x - y)[Math.floor((full.length - 1) / 2)];
  return `The coming weeks hold about ${mid("n")} classes, ${mid("c")} of them core. No suggestion changes either number.`;
}

/** Decision 147 (b): Hide never claims to save a holding fee. */
export function hideCoreNote(money, holding) {
  const fee = holding > 0 ? `the ${money(holding)} holding fee` : "the holding fee";
  return `Hiding only takes the class off the member side. It is still core, so if nobody comes the coach is still paid ${fee}.`;
}

/** Decision 147 part 4: said before a class is set to run whatever the bookings. */
export function coreCostNote(money, holding) {
  if (!(holding > 0)) return "As core it costs the holding fee even if nobody comes.";
  return `As core it costs ${money(holding)} even if nobody comes.`;
}
