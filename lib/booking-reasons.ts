import { CREATOR_REASONS } from "@/lib/creator";

/**
 * Every failure reason book_class() can return, in the member's words.
 *
 * The gate itself lives in SQL and is not duplicated here — this maps a code to
 * a sentence, nothing more. An unmapped code falls through to the raw code
 * rather than a generic "cannot book", because Business Rules §2.1 requires the
 * member to be told which rule stopped them.
 *
 * In a plain module (not a "use server" file, which may only export async
 * functions) so both the member booking actions and the Decision 88 checkout
 * actions share the one map.
 */
export const REASONS: Record<string, string> = {
  not_found: "That class no longer exists.",
  member_not_found: "We could not find your membership record.",
  member_wrong_studio: "That class belongs to a different studio.",
  not_authorised: "You are not allowed to book that.",
  unsupported_payment_source: "That payment method cannot be chosen here.",
  class_cancelled: "That class has been cancelled.",
  class_completed: "That class has already finished.",
  class_in_past: "That class has already started.",
  class_ended: "That class has already ended.",
  outside_booking_window: "That class is further ahead than you can book yet.",
  // Decision 25. The other "not yet": the MONTH is not on the timetable, which
  // is about the class rather than about how far ahead this member may book.
  month_not_published: "That month's timetable has not been published yet.",
  past_booking_cutoff: "Booking has closed for that class.",
  waiver_not_signed: "Please sign the studio waiver before booking.",
  // Decision 34 Part B: require_waiver is on but the studio hasn't published one.
  waiver_unavailable: "This studio hasn't published its waiver yet. Please ask the studio.",
  member_not_active: "Your membership is not active.",
  already_booked: "You are already on the list for that class.",
  daily_limit_reached: "You have reached your class limit for that day.",
  future_limit_reached: "You have reached your limit of classes booked ahead.",
  class_type_not_in_plan: "Your plan does not cover that class type.",
  class_full: "That class is full and has no waitlist.",
  // Decision 133: coaches join a class, never lead it.
  coach_join_first: "Coaches can join a class once a member has booked it.",
  coach_own_class: "You're teaching this class.",
  join_last_seat: "This class is full.",
  waitlist_closed: "The waitlist has closed for that class.",
  // Decision 30 belt: an eligible member's first class is free — the UI routes
  // them to the free path, so this is only reached by a direct call.
  use_free_first: "Your first class here is free. Book it as your free class.",
  // Decision 73: the studio caps how many unpaid bookings a member may hold.
  pay_first: "Pay for your booked class first, or pay at the desk when you come in.",
  // Decision 73: a provisional free first class blocks other bookings until it's confirmed.
  free_first_pending: "Your free first class isn't confirmed yet. You can book more once it is.",
  // Decision 73 (c): pay at the desk has been turned off for this member.
  desk_pay_blocked: "Pay online to book. Paying at the desk is not available on this account.",
  // Decision 103 (p): the studio takes payment online only.
  pay_online: "Pay online to book this class.",
  // Decision 88 (e): one unpaid online seat at a time.
  hold_open: "Finish paying for your held class first, or cancel the hold.",
  // Decision 88 (d): a private pack only books private sessions.
  private_pack_not_for_class: "That pack is for private sessions. Choose another option.",
  // Decision 98: a same-person twin has already had a free class.
  duplicate: "It looks like you've had a free class with us before. You can still book this one by paying.",
  // Decision 100: staff pinned a plan in the "Pay with" dropdown that does not
  // cover this class type.
  plan_not_covering: "That plan does not cover this class.",
  fee_choice_required: "Choose whether the reservation fee is due or waived.",
  // Decision 48: a class with no instructor assigned yet.
  not_staffed_yet: "No coach is assigned to this class yet.",
  // Decision 91: a class hidden from members.
  class_hidden: "This class is hidden from members.",
  // Decision 24: a plan that does not cover peak classes.
  peak_not_allowed: "Their plan does not cover peak classes.",
  // Decision 49: a paused membership.
  membership_frozen: "Their membership is paused.",
  // Decision 30 free-first eligibility refusals (staff "free first class" path).
  already_had_free: "Their free first class has already been used.",
  covered_by_plan: "Their plan covers this class, so book it on the plan.",
  already_member: "They are already a member, so the free class does not apply.",
  not_first: "The free class is for first-timers only.",
  missed: "They missed their free class, so it counts as used.",
  late_cancel: "They cancelled their free class late, so it counts as used.",
  not_enabled: "Free first classes are off for this studio.",
  // Decision 30(e): free-first on a flex class is off (core-only), no override given.
  flex_not_allowed: "Free first classes are core classes only. Pick a core class, or allow it on this flex class.",
  not_trial_class: "This class isn't open for a free first class.",
  free_first_closed_here: "This class isn't open for a free first class.",
  free_seats_full: "The free first-class spots for this class are full.",
  no_reservation_fee: "Free first classes don't carry a reservation fee here.",
  // Decision 134: creator sessions (the sentences live with the creator helpers).
  ...CREATOR_REASONS,
};

/** The one generic fallback when a refusal has no sentence (no em dash). */
export const GENERIC_FAILURE = "That didn't work. Please try again.";

/**
 * Every refusal the reservation path (startReservation: reserve_free_first and
 * xendit_begin_reservation) can return, in the member's words. Decision 103(a)
 * note, 19 Nov 2026: fee_waived and not_due are server guards; a waived member
 * is routed to the ordinary free path and should never meet them.
 */
export const RESERVE_REASONS: Record<string, string> = {
  no_reservation_fee: "This class does not need a reservation fee.",
  not_authorised: "You are not signed in.",
  not_found: "That class could not be found.",
  class_not_bookable: "That class is not open for booking.",
  class_in_past: "That class has already started.",
  class_ended: "That class has already ended.",
  class_full: "That class is full.",
  not_first: "Your free first class has already been used.",
  already_had_free: "Your free first class has already been used.",
  covered_by_plan: "Your plan covers this class. Book it on your plan.",
  already_member: "This looks like an existing account.",
  missed: "Your free class was used when you missed it.",
  late_cancel: "Your free class was used.",
  duplicate: "Your free first class has already been used.",
  not_staffed_yet: "This class isn’t open for booking yet.",
  class_hidden: "That class isn’t available.",
  past_booking_cutoff: "Booking has closed for that class.",
  outside_booking_window: "That class isn’t open for booking yet.",
  free_first_closed_here: "This class isn’t open to first-timers.",
  flex_not_allowed: "Free classes are on core classes only here.",
  not_trial_class: "This class isn’t open to first-timers.",
  free_seats_full: "The free spots for this class are taken.",
  // Decision 133: a coach's own free first class joins, never leads.
  coach_join_first: "Coaches can join a class once a member has booked it.",
  coach_own_class: "You're teaching this class.",
  peak_not_allowed: "Free classes aren’t available at peak times.",
  month_not_published: "That class isn’t open for booking yet.",
  fee_waived: "Your reservation fee is waived. Book the class without paying.",
  not_enabled: "Reservations are not open right now.",
  not_due: "This class is already booked. Nothing to pay.",
};

/** The sentence for a reservation refusal, or the generic fallback. */
export function reserveReasonSentence(reason: string | null | undefined): string {
  return RESERVE_REASONS[reason ?? ""] ?? GENERIC_FAILURE;
}
