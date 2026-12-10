import { formatMoney } from "./format-money.mjs";

// Decision 90 (c): what the "Bring a friend" section saves. One switch. The
// retired members-only column (guest_invites_members_only) is never written,
// so its stored value stays as it was.
export function guestPassesPayload(fd) {
  return { guest_passes_enabled: String(fd.get("guest_passes_enabled") ?? "") === "on" };
}

/**
 * Decision 90 (c) wording note (Step 59a): the staff Settings wording for the
 * "Bring a friend" section. The help text names the reservation fee when the
 * studio charges one; a missing or zero fee reads as free.
 */
export function friendSettingsCopy(feeCents, currency) {
  const fee = Number(feeCents ?? 0);
  const tail = "One free first class per person, ever. One friend per active pack or membership. "
    + "The friend signs the waiver in the app before class.";
  return {
    heading: "Bring a friend",
    label: "Let members bring a friend.",
    sentence: "A member with an active paid pack or membership can invite one friend to a class they are booked in.",
    help: fee > 0
      ? `The friend pays the ${formatMoney(fee, currency)} reservation fee to hold the spot and gets it back as credit when they attend. ${tail}`
      : `The friend's first class is free. ${tail}`,
  };
}

/** Decision 90 (c), Step 59b: what the section says after a save. */
export function friendSavedMessage(on) {
  return on
    ? "Saved. Members with a paid pack or membership can now bring a friend."
    : "Saved. Bring a friend is hidden. Friends already booked keep their place.";
}

/** The feature name the Templates page shows beside a template that depends on it. */
export const FRIEND_FEATURE_LABEL = "Bring a friend";

/**
 * The roster's first-class chip, by how the seat was made (Step 59b).
 *   broughtBy    bookings.brought_by_member_id: a seat made by book_friend (Decision 90).
 *   passHostId   the guest pass's host: a seat made the old Decision 26 way.
 *   hasPass      a host-null pass is a free first class nobody brought (Decision 30).
 * Null when the seat is none of these.
 */
export function firstClassChip({ broughtBy, hasPass, passHostId }) {
  if (broughtBy) return "Friend · first time";
  if (passHostId) return "Guest · first time";
  if (hasPass) return "First class (free)";
  return null;
}
