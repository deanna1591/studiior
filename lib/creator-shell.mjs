// Decision 134 (f): a creator-only account lives in a creator shell. Pure, so the
// tab sets, the route guard and the Home line are unit-tested; MemberShell,
// memberScreen (lib/member.ts), the cached Book frame and Home call it.
import { statusLine, nextReelDue } from "./creator-status.mjs";

/** The three shells member_bootstrap names. Anything else is the member shell. */
export function shellOf(v) {
  return v === "creator" || v === "prize" ? v : "member";
}

export const CREATOR_TABS = [
  { href: "/creator", label: "Creator", icon: "camera" },
  { href: "/check-in", label: "Check in", icon: "qr" },
  { href: "/account", label: "Account", icon: "user" },
];

// The prize shell: a prize-only winner books with the prize plan (book_class
// keeps it to ordinary classes), so Book comes back as the second tab.
export const PRIZE_TABS = [
  { href: "/creator", label: "Creator", icon: "camera" },
  { href: "/book", label: "Book", icon: "calendar" },
  { href: "/check-in", label: "Check in", icon: "qr" },
  { href: "/account", label: "Account", icon: "user" },
];

/** The tab set for a shell, or null for the member shell's own five. */
export function tabsFor(shell) {
  const s = shellOf(shell);
  return s === "creator" ? CREATOR_TABS : s === "prize" ? PRIZE_TABS : null;
}

const under = (path, p) => path === p || path.startsWith(p + "/");

// Reachable in both creator shells: the creator page, checking in (the tab and
// the door page), Account and the parts it keeps (details, delete, emails),
// the waiver, messages, buying a plan, and the payment result pages.
const CREATOR_OK = ["/creator", "/check-in", "/checkin", "/account/profile", "/account/delete",
  "/account/deleted", "/messages", "/settings", "/waiver", "/buy"];
// The prize shell adds Book and what booking needs.
const PRIZE_OK = ["/book", "/class", "/account/classes"];

/**
 * Where a page in this shell redirects to, or null to stay. The member shell
 * never redirects. "/" (Home, and so the cold start) goes to /creator.
 */
export function shellRedirect(shell, path) {
  const s = shellOf(shell);
  if (s === "member") return null;
  const p = String(path || "/").split("?")[0];
  if (p === "/account") return null;
  if (CREATOR_OK.some((x) => under(p, x))) return null;
  if (s === "prize" && PRIZE_OK.some((x) => under(p, x))) return null;
  return "/creator";
}

/** Account rows the creator shells keep (by href); the member shell keeps all. */
export function accountRowAllowed(shell, href) {
  if (shellOf(shell) === "member") return true;
  return ["/account/profile", "/messages", "/settings"].includes(href);
}

/**
 * Decision 134 (f): the Intro Offer card's sentence, from the plan, never typed.
 * "Loved your class? Our Intro Offer gives you 3 classes in 14 days".
 */
export function upsellLine(u) {
  if (!u || !u.name) return null;
  const n = Number(u.credits), d = Number(u.validity_days);
  const classes = Number.isFinite(n) && n > 0 ? `${n} ${n === 1 ? "class" : "classes"}` : "classes";
  const days = Number.isFinite(d) && d > 0 ? ` in ${d} ${d === 1 ? "day" : "days"}` : "";
  return `Loved your class? Our ${u.name} gives you ${classes}${days}`;
}

const fmtDay = (ymd) => {
  const [y, m, d] = ymd.split("-").map(Number);
  return new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", weekday: "short", day: "numeric", month: "short" })
    .format(new Date(Date.UTC(y, m - 1, d)));
};

/**
 * Decision 134 (f): the Home card's one line for a creator with a real plan:
 * the next session or the next due item, whichever is sooner; else the status.
 * `c` is one campaign from creator_home; `now` an ISO instant.
 */
export function creatorHomeLine(c, timeZone, now = new Date().toISOString()) {
  if (!c) return null;
  const p = c.progress ?? null;
  const today = p?.today ?? now.slice(0, 10);
  const items = [];
  const b = c.booking;
  if (b && ["booked", "pending_payment", "waitlisted"].includes(b.status) && b.starts_at > now) {
    const day = new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" })
      .format(new Date(b.starts_at));
    const time = new Intl.DateTimeFormat("en-GB", { timeZone, hour: "numeric", minute: "2-digit" }).format(new Date(b.starts_at));
    items.push({ day, line: `Your creator session, ${fmtDay(day)} at ${time}` });
  }
  if (p) {
    if (p.status === "post_due" && p.post_due) items.push({ day: p.post_due, line: `Your post is due ${fmtDay(p.post_due)}` });
    if (p.status === "insights_due" && p.insights_due) items.push({ day: p.insights_due, line: `Your insights are due ${fmtDay(p.insights_due)}` });
    if (p.status === "winner_reel_due") {
      const due = nextReelDue(p.visits, today);
      if (due) items.push({ day: due, line: `Your next Reel is due ${fmtDay(due)}` });
    }
  }
  items.sort((a, b2) => a.day.localeCompare(b2.day));
  if (items.length) return items[0].line;
  return p ? statusLine(p) : "Your Creator Collab page";
}
