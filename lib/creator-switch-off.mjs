// Decision 134 (k): switching off a creator session on a committed, empty flex
// class past its cut-off cancels it. The database asks first (reason
// confirm_cancel); these are the words the staff popup shows.

export const SWITCH_OFF_WARNING = "This class has no bookings. Switching off the creator session cancels it now.";
export const SWITCH_OFF_CONFIRM_LABEL = "Cancel the class";
export const SWITCH_OFF_KEEP_LABEL = "Keep it as a creator session";

/**
 * Turns set_creator_session's answer into what the popup shows.
 * `on` is true when the switch was being turned on.
 */
export function creatorSwitchOutcome(res, on) {
  if (res && res.ok === false) {
    if (res.reason === "confirm_cancel") {
      return { ok: false, confirm: true, cancelled: false, message: SWITCH_OFF_WARNING };
    }
    return { ok: false, confirm: false, cancelled: false, message: "That could not be done." };
  }
  if (on) return { ok: true, confirm: false, cancelled: false, message: "This class is now a creator session." };
  if (res && res.decided === "cancelled") {
    return { ok: true, confirm: false, cancelled: true, message: "Creator session switched off. The class had no bookings, so it is cancelled." };
  }
  return { ok: true, confirm: false, cancelled: false, message: "Back to an ordinary class." };
}
