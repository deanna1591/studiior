// Decision 132: a plan's sale window, in one place so the staff list, the
// staff sell lists and every member and guest buy screen say the same thing.
// The refusal sentence mirrors plan_sale_refusal_run in SQL, which is what the
// purchase paths enforce; this module is presentation only. No em dashes.

import { fmtClock } from "./clock.mjs";

export const NOT_ON_SALE_TAG = "Not on sale";
export const ENDED_SENTENCE = "This offer has ended.";

function ms(v) {
  if (v == null || v === "") return null;
  const t = typeof v === "number" ? v : Date.parse(String(v));
  return Number.isFinite(t) ? t : null;
}

/** "before" the start, "after" the end, else "on" (no window is always on). */
export function saleState(plan, now = Date.now()) {
  const n = ms(now) ?? Date.now();
  const end = ms(plan?.sale_ends_at);
  const start = ms(plan?.sale_starts_at);
  if (end != null && end <= n) return "after";
  if (start != null && start > n) return "before";
  return "on";
}

export function isOnSale(plan, now = Date.now()) {
  return saleState(plan, now) === "on";
}

function parts(iso, timeZone) {
  const p = Object.fromEntries(
    new Intl.DateTimeFormat("en-GB", { timeZone, year: "numeric", month: "short", day: "numeric" })
      .formatToParts(new Date(ms(iso))).map((x) => [x.type, x.value]),
  );
  return { day: String(Number(p.day)), month: p.month, year: p.year };
}

/** "15 Dec", with the year when it is not this year in the studio's zone. */
export function saleDate(iso, timeZone, now = Date.now()) {
  const d = parts(iso, timeZone);
  const y = parts(new Date(ms(now) ?? Date.now()).toISOString(), timeZone).year;
  return d.year === y ? `${d.day} ${d.month}` : `${d.day} ${d.month} ${d.year}`;
}

/** The staff plans list chip: "Starts 15 Dec", "Ends 15 Dec", "Ended", or null. */
export function saleChip(plan, timeZone, now = Date.now()) {
  const s = saleState(plan, now);
  if (s === "after") return "Ended";
  if (s === "before") return `Starts ${saleDate(plan.sale_starts_at, timeZone, now)}`;
  if (plan?.sale_ends_at) return `Ends ${saleDate(plan.sale_ends_at, timeZone, now)}`;
  return null;
}

/** What a buyer is told outside the window, or null while on sale. */
export function saleRefusal(plan, timeZone, timeFormat = "24h", now = Date.now()) {
  const s = saleState(plan, now);
  if (s === "after") return ENDED_SENTENCE;
  if (s === "before") {
    return `This offer starts ${saleDate(plan.sale_starts_at, timeZone, now)} at ${fmtClock(plan.sale_starts_at, timeZone, timeFormat)}.`;
  }
  return null;
}

function zoneOffsetMs(instant, timeZone) {
  const p = Object.fromEntries(
    new Intl.DateTimeFormat("en-US", {
      timeZone, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit",
      hour: "2-digit", minute: "2-digit", second: "2-digit",
    }).formatToParts(instant).map((x) => [x.type, x.value]),
  );
  const asIfUtc = Date.UTC(Number(p.year), Number(p.month) - 1, Number(p.day),
    Number(p.hour) % 24, Number(p.minute), Number(p.second));
  return asIfUtc - instant.getTime();
}

/** A form's "2026-12-15T09:00" in the studio's zone to an ISO instant, or null when blank. */
export function localInputToIso(value, timeZone) {
  const v = String(value ?? "").trim();
  const m = /^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})$/.exec(v);
  if (!m) return null;
  const guess = new Date(`${m[1]}T${m[2]}:00Z`);
  let t = guess.getTime() - zoneOffsetMs(guess, timeZone);
  t = guess.getTime() - zoneOffsetMs(new Date(t), timeZone);
  return new Date(t).toISOString();
}

/** An ISO instant to the form's "2026-12-15T09:00" in the studio's zone, or "" when null. */
export function isoToLocalInput(iso, timeZone) {
  if (ms(iso) == null) return "";
  const p = Object.fromEntries(
    new Intl.DateTimeFormat("en-CA", {
      timeZone, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit",
      hour: "2-digit", minute: "2-digit",
    }).formatToParts(new Date(ms(iso))).map((x) => [x.type, x.value]),
  );
  return `${p.year}-${p.month}-${p.day}T${p.hour}:${p.minute}`;
}
