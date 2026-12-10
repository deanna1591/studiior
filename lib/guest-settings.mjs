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
