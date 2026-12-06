// Decision 134 (f), amended by 134 (g): the creator side's tab set, the Account
// rows each side keeps, the Intro Offer line and the Home line. Pure, so they
// are unit-tested; MemberShell, Account, the creator page and Home call it.
// The 134 (f) prize shell and route guard are retired: a winner books on the
// member side, and no page redirects a creator (lib/app-area.mjs has the side).
import { statusLine, nextReelDue } from "./creator-status.mjs";

export const CREATOR_TABS = [
  { href: "/creator", label: "Creator", icon: "camera" },
  { href: "/check-in", label: "Check in", icon: "qr" },
  { href: "/account", label: "Account", icon: "user" },
];

/** The tab set for a side: the creator side's three, or null for the member five. */
export function tabsFor(side) {
  return side === "creator" ? CREATOR_TABS : null;
}

/** Account rows the creator side keeps (by href); the member side keeps all. */
export function accountRowAllowed(side, href) {
  if (side !== "creator") return true;
  return ["/account/profile", "/messages", "/settings"].includes(href);
}

/** Decision 134 (g): the switch entry on Account, by side, or null without a creator side. */
export function sideSwitch(side, hasCreator) {
  if (!hasCreator) return null;
  return side === "creator"
    ? { href: "/?area=member", label: "Switch to member", sub: "Book classes, your plan and your history" }
    : { href: "/creator?area=creator", label: "Switch to creator", sub: "Your creator page: your session, your post and what is next" };
}

/**
 * Decision 134 (f): the Intro Offer card's sentence, from the plan, never typed.
 * "Loved your class? Our Intro Offer gives you 3 classes in 14 days".
 * Decision 134 (j): after a late cancel or a no-show (missed) it drops the opening.
 */
export function upsellLine(u) {
  if (!u || !u.name) return null;
  const n = Number(u.credits), d = Number(u.validity_days);
  const classes = Number.isFinite(n) && n > 0 ? `${n} ${n === 1 ? "class" : "classes"}` : "classes";
  const days = Number.isFinite(d) && d > 0 ? ` in ${d} ${d === 1 ? "day" : "days"}` : "";
  return `${u.missed ? "" : "Loved your class? "}Our ${u.name} gives you ${classes}${days}`;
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
