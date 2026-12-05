// Decision 128 part 3, 128 (a) and 128 (b): when the member app asks to turn on
// notifications. Pure, so the rule is unit-tested; lib/push-native.ts
// re-exports it.
//
// 128 (b): the FIRST ask is a sheet on the first screen after sign-in (Home for
// members, /creator for creators, /instructor for coaches). Not now hides it for
// 30 days, then it shows once more; after a second Not now it never shows again.
// The after-booking ask (128) and the first-coach-page ask (128 (a)) are now a
// second chance only, after a first Not now. Every ask on this phone shares one
// Not now record per side: studiior.push.notnow (member and creator) and
// studiior.push.coachnotnow (coach), { at, bookings?, count }. A record written
// before 128 (b) has no count and counts as one Not now.

export const ASK_AGAIN_MS = 30 * 24 * 60 * 60 * 1000;

export const FIRST_LINES = {
  member: "Get a ping when your class is confirmed, when a spot opens, and when your plan is about to run out",
  coach: "Get a ping when a class is confirmed or your schedule changes",
  creator: "Get a ping when your session is confirmed and when your post or insights are due",
};
export const COACH_ASK_LINE = FIRST_LINES.coach;

export const DENIED_LINE = "Notifications are off for this app. Turn them on in your phone's Settings";
export const ANDROID_STEPS = "Open Settings, then Apps, then {app}, then Notifications, and turn them on.";

// The Not now record, or null. Unreadable counts as none.
export function readNotNow(raw) {
  if (!raw) return null;
  try {
    const n = JSON.parse(raw);
    const at = Number(n?.at);
    if (!Number.isFinite(at)) return null;
    const count = Number.isFinite(Number(n?.count)) && Number(n.count) >= 1 ? Math.floor(Number(n.count)) : 1;
    return { at, count, bookings: Number.isFinite(Number(n?.bookings)) ? Number(n.bookings) : 0 };
  } catch {
    return null;
  }
}

// The record after one more Not now.
export function nextNotNow(raw, now, bookings) {
  const prev = readNotNow(raw);
  return JSON.stringify({ at: now, bookings: Number(bookings) || 0, count: (prev?.count ?? 0) + 1 });
}

// Not asked yet by the system (iOS "prompt"; Android 13+ "prompt" or
// "prompt-with-rationale"). granted, denied and unknown are never asked.
export function canPrompt(perm) {
  return perm === "prompt" || perm === "prompt-with-rationale";
}

// After Not now: may this side ask again? Once, after 30 days.
function againAllowed(rec, now) {
  if (!rec) return true;
  return rec.count < 2 && now - rec.at >= ASK_AGAIN_MS;
}

// The first screen after sign-in for each side.
export function firstScreenKind(pathname) {
  const p = String(pathname || "");
  if (p === "/") return "member";
  if (p === "/creator") return "creator";
  if (p === "/instructor") return "coach";
  return null;
}

// 128 (b): the first-open sheet. held: the phone-number sheet, the waiver card
// or another first-open sheet was on screen during this launch (phone first,
// push on the next open).
export function shouldAskFirst({ pathname, coach, perm, notNow, coachNotNow, off, held, now }) {
  if (off || held || !canPrompt(perm)) return null;
  const kind = firstScreenKind(pathname);
  if (!kind) return null;
  if (kind === "coach" && !coach) return null;
  const rec = readNotNow(kind === "coach" ? coachNotNow : notNow);
  return againAllowed(rec, now) ? kind : null;
}

// 128 second chance: after a first Not now, another booking at least 30 days
// later. Never without a first Not now (the first-open sheet is the first ask),
// never after a second, never while the switch is off.
export function shouldAsk(bookings, now, notNow, off) {
  if (off || !(bookings >= 1)) return false;
  const rec = readNotNow(notNow);
  if (!rec || rec.count >= 2) return false;
  return bookings > rec.bookings && now - rec.at >= ASK_AGAIN_MS;
}

// 128 (a) second chance: any coach page (not the first-open screen itself, which
// the first-open rule covers), after a first Not now and 30 days.
export function isCoachPage(pathname) {
  const p = String(pathname || "");
  return (p === "/instructor" || p.startsWith("/instructor/"))
    && !/^\/instructor\/(login|claim|install)(\/|$)/.test(p);
}
export function shouldAskCoach({ coach, pathname, now, notNow, off }) {
  if (off || !coach || !isCoachPage(pathname)) return false;
  const rec = readNotNow(notNow);
  if (!rec || rec.count >= 2) return false;
  return now - rec.at >= ASK_AGAIN_MS;
}

// 128 (b) part 4: what a refused phone shows. Only "denied" counts: Android 12
// and earlier always report granted, so they never see it.
export function deniedHelp(perm, platform) {
  if (perm !== "denied") return null;
  if (platform === "ios") return "ios";
  if (platform === "android") return "android";
  return null;
}
export function androidSteps(appName) {
  return ANDROID_STEPS.replace("{app}", String(appName || "this app"));
}
// iOS: the system opens the app's own Settings page for this address; the shell
// hands any address it does not serve to the system.
export const IOS_SETTINGS_URL = "app-settings:";
