// Decision 132 (a): the Coming soon card on /buy. One place builds the
// "Starts ..." line, the .ics file and the Google Calendar link, so the card,
// the route and the staff preview say the same thing. Plain ESM so node can
// test it. No em dashes: members read every string here.

import { fmtClock } from "./clock.mjs";

export const ADD_TO_CALENDAR = "Add to my calendar";
export const ADD_TO_GOOGLE = "Add to Google Calendar";

const HOUR = 3_600_000;

function ms(v) {
  if (v == null || v === "") return null;
  const t = v instanceof Date ? v.getTime() : typeof v === "number" ? v : Date.parse(String(v));
  return Number.isFinite(t) ? t : null;
}

/** "before" the start, "on" inside the window (or no window), "after" the end. */
export function windowState(plan, now = Date.now()) {
  const n = ms(now) ?? Date.now();
  const start = ms(plan?.sale_starts_at);
  const end = ms(plan?.sale_ends_at);
  if (end != null && end <= n) return "after";
  if (start != null && start > n) return "before";
  return "on";
}

/** Milliseconds until the window next changes state, or null when it never will. */
export function msToNextFlip(plan, now = Date.now()) {
  const n = ms(now) ?? Date.now();
  const next = [ms(plan?.sale_starts_at), ms(plan?.sale_ends_at)].filter((t) => t != null && t > n);
  return next.length ? Math.min(...next) - n : null;
}

/** "Starts Saturday 12 Dec, 12:00 AM" in the studio's zone and clock format. */
export function startsLine(iso, timeZone, timeFormat = "24h") {
  const d = new Intl.DateTimeFormat("en-GB", { timeZone, weekday: "long", day: "numeric", month: "short" })
    .formatToParts(new Date(ms(iso)));
  const p = Object.fromEntries(d.map((x) => [x.type, x.value]));
  return `Starts ${p.weekday} ${Number(p.day)} ${p.month}, ${fmtClock(iso, timeZone, timeFormat)}`;
}

function firstLine(text) {
  return String(text ?? "").split(/\r?\n|\r/).map((s) => s.trim()).find(Boolean) ?? "";
}

/**
 * The event both calendars get. `studio` carries name, app_banner_name,
 * timezone and time_format; `origin` is the member host origin.
 */
export function planEvent(plan, studio, origin) {
  const start = ms(plan.sale_starts_at);
  const endRaw = ms(plan.sale_ends_at);
  const hasEnd = endRaw != null && endRaw > start;
  const end = hasEnd ? endRaw : start + HOUR;
  const short = (studio.app_banner_name ?? "").trim() || studio.name;
  const head = [plan.badge?.trim(), short, plan.name].filter(Boolean).join(" ");
  const line = firstLine(plan.description);
  const url = `${origin}/buy/${plan.id}`;
  const tf = studio.time_format ?? "24h";
  const details = hasEnd
    ? `${url}\nEnds ${fmtClock(new Date(end).toISOString(), studio.timezone, tf)}`
    : url;
  return { title: line ? `${head}: ${line}` : head, details, url, start, end, hasEnd };
}

/** 20261211T160000Z */
export function icsStamp(t) {
  return new Date(t).toISOString().replace(/[-:]/g, "").replace(/\.\d{3}Z$/, "Z");
}

/** RFC 5545 TEXT escaping. */
export function icsText(s) {
  return String(s ?? "").replace(/\r\n?/g, "\n").replace(/\\/g, "\\\\")
    .replace(/;/g, "\\;").replace(/,/g, "\\,").replace(/\n/g, "\\n");
}

/** Fold one content line at 75 octets, never inside a UTF-8 character. */
export function foldLine(line) {
  const enc = new TextEncoder();
  const out = [];
  let cur = "", bytes = 0, limit = 75;
  for (const ch of line) {
    const b = enc.encode(ch).length;
    if (bytes + b > limit) {
      out.push(cur);
      cur = " "; bytes = 1; limit = 75;
    }
    cur += ch; bytes += b;
  }
  out.push(cur);
  return out.join("\r\n");
}

/** The .ics file, CRLF line ends, folded. */
export function buildIcs(plan, studio, { origin, host, now = Date.now() }) {
  const ev = planEvent(plan, studio, origin);
  const alarm = (trigger, text) => [
    "BEGIN:VALARM", "ACTION:DISPLAY", `DESCRIPTION:${icsText(text)}`, trigger, "END:VALARM",
  ];
  const lines = [
    "BEGIN:VCALENDAR",
    "VERSION:2.0",
    "PRODID:-//Studiior//Coming soon//EN",
    "CALSCALE:GREGORIAN",
    "METHOD:PUBLISH",
    "BEGIN:VEVENT",
    `UID:${plan.id}@${host}`,
    `DTSTAMP:${icsStamp(ms(now) ?? Date.now())}`,
    `DTSTART:${icsStamp(ev.start)}`,
    `DTEND:${icsStamp(ev.end)}`,
    `SUMMARY:${icsText(ev.title)}`,
    `DESCRIPTION:${icsText(ev.details)}`,
    `URL:${ev.url}`,
    ...alarm("TRIGGER;RELATED=START:-PT15M", `${plan.name} starts in 15 minutes`),
    ...alarm("TRIGGER;RELATED=START:PT0S", `${plan.name} is on now`),
    ...(ev.hasEnd ? alarm("TRIGGER;RELATED=END:-PT4H", `${plan.name} ends in 4 hours`) : []),
    "END:VEVENT",
    "END:VCALENDAR",
  ];
  return lines.map(foldLine).join("\r\n") + "\r\n";
}

/** The Google Calendar template link, from the same event. */
export function googleCalendarUrl(plan, studio, origin) {
  const ev = planEvent(plan, studio, origin);
  const q = [
    "action=TEMPLATE",
    `text=${encodeURIComponent(ev.title)}`,
    `dates=${icsStamp(ev.start)}/${icsStamp(ev.end)}`,
    `details=${encodeURIComponent(ev.details)}`,
    `ctz=${encodeURIComponent(studio.timezone)}`,
  ].join("&");
  return `https://calendar.google.com/calendar/render?${q}`;
}

/** The download's file name: "rpc-12-classes-for-the-price-of-10.ics". */
export function icsFileName(plan, studio) {
  const short = (studio.app_banner_name ?? "").trim() || studio.name;
  const slug = `${short} ${plan.name}`.toLowerCase().normalize("NFKD")
    .replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 60);
  return `${slug || "plan"}.ics`;
}

/** The route's path for a plan, on the member host. */
export function reminderPath(planId) {
  return `/buy/${planId}/reminder.ics`;
}
