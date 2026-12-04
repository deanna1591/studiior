// Decision 128 part 3: when the member app asks to turn on notifications.
// Pure, so the rule is unit-tested; lib/push-native.ts re-exports it.

export const ASK_AGAIN_MS = 30 * 24 * 60 * 60 * 1000;

// Ask after the first booking. After Not now ({ at, bookings } remembered on
// the device), ask again only after another booking at least 30 days later.
// Never while the Profile switch is off.
export function shouldAsk(bookings, now, notNow, off) {
  if (off || !(bookings >= 1)) return false;
  if (!notNow) return true;
  try {
    const n = JSON.parse(notNow);
    return bookings > Number(n.bookings) && now - Number(n.at) >= ASK_AGAIN_MS;
  } catch {
    return true;
  }
}

// Decision 128 (a): coaches are asked on the coach side, not after a booking.
// The first /instructor page a coach of this studio opens in the app asks once;
// after Not now (remembered on the device) it asks again only 30 days later.
// Never while the switch is off. Member pages keep the member rule above.
export const COACH_ASK_LINE = "Get a ping when a class is confirmed or your schedule changes";
export function isCoachPage(pathname) {
  const p = String(pathname || "");
  return (p === "/instructor" || p.startsWith("/instructor/"))
    && !/^\/instructor\/(login|claim|install)(\/|$)/.test(p);
}
export function shouldAskCoach({ coach, pathname, now, notNow, off }) {
  if (off || !coach || !isCoachPage(pathname)) return false;
  if (!notNow) return true;
  try {
    return now - Number(JSON.parse(notNow).at) >= ASK_AGAIN_MS;
  } catch {
    return true;
  }
}
