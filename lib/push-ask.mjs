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
