// Decision 151, build 1. Pure helpers for the Bestie Pass screens.
//
// No Next imports on purpose: this runs under `node --test`
// (test/bestie.test.mjs) and inside the member pages. The database fixes every
// amount (bestie_begin); these only show the member what it will be.

export const BESTIE_MIN = 2;
export const BESTIE_MAX = 6;

/** The price each for a group of this size, or null for a size that is not sold. */
export function bestiePriceEach(size, offer) {
  if (!Number.isInteger(size) || size < BESTIE_MIN || size > BESTIE_MAX) return null;
  const cents = size === 2 ? offer?.price_pair_cents : offer?.price_group_cents;
  return Number.isInteger(cents) && cents > 0 ? cents : null;
}

/** What the host pays for the whole group, or null. */
export function bestieTotal(size, offer) {
  const each = bestiePriceEach(size, offer);
  return each === null ? null : each * size;
}

/** The group sizes a class has room for: 2 up to 6, never more than its free seats. */
export function bestieSizes(free) {
  const top = Math.min(BESTIE_MAX, Number.isFinite(free) ? Math.floor(free) : 0);
  const out = [];
  for (let n = BESTIE_MIN; n <= top; n++) out.push(n);
  return out;
}

/** What each student saves against the regular price, or null when there is none to compare. */
export function bestieSaving(size, offer) {
  const each = bestiePriceEach(size, offer);
  const regular = offer?.regular_cents;
  if (each === null || !Number.isInteger(regular) || regular <= each) return null;
  return regular - each;
}

/** The share link path for a group. */
export function bestieJoinPath(token) {
  return `/bestie/join/${encodeURIComponent(String(token ?? ""))}`;
}

/** The sentence shown when a claim is refused. */
export function bestieClaimMessage(reason) {
  switch (reason) {
    case "waiver": return "Please sign the waiver first, then come back to claim your seat.";
    case "no_member": return "Finish creating your account first, then open the link again.";
    case "no_seats": return "Every seat in this group has been claimed.";
    case "already_booked": return "You are already booked on this class.";
    case "class_closed": return "This class has already started or is no longer running.";
    case "not_found": return "This link is not working. Ask your host to send it again.";
    default: return "We could not claim your seat. Please try again.";
  }
}

/** The sentence about a free first class a claim would cancel, or "" (Decision 151, 3 (i)). */
export function bestieFreeFirstNote(count, feeText) {
  if (!count) return "";
  const base = "Your free first class will be cancelled at no charge, because Bestie Pass takes its place.";
  return feeText
    ? `${base} The ${feeText} reservation fee you paid stays on your account as reservation credit.`
    : base;
}
