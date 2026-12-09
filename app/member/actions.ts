"use server";

import { revalidatePath } from "next/cache";
import { saleRefusal } from "@/lib/plan-sale";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { getMemberContext } from "@/lib/auth";
import { stripeFor } from "@/lib/stripe";
import { memberOrigin, currentMemberOrigin, currentSlug } from "@/lib/tenant";
import { claimWaitingPlans } from "@/lib/guest-claim";
import { buildAuthCallback, safeNext } from "@/lib/auth-redirect";
import { markPasswordSet } from "@/lib/password-mark";
import { boxTicked, marketingMetadata } from "@/lib/marketing-consent";
import { linkRequest } from "@/lib/password-card";
import { selfRefusal, type CheckInAnswer } from "@/lib/checkin-refusal";
import { requestOutcome, resetNext, validateNewPassword } from "@/lib/password-reset";
import { fmtDeadlineShort } from "@/lib/time";
import { cancelResult } from "@/lib/cancel-notice";
import type { SeatKind } from "@/lib/cancel-notice";
import { normalisePhone, PHONE_INVALID } from "@/lib/phone";
import { moveResultLine, refusalSentence } from "@/lib/flex-rescue";
import type { TablesUpdate } from "@/lib/database.types";

export type SignInResult = { error: string } | { ok: true } | null;

export async function signIn(_prev: SignInResult, formData: FormData): Promise<SignInResult> {
  const supabase = createClient();
  const { data: signed, error } = await supabase.auth.signInWithPassword({
    email: String(formData.get("email") ?? ""),
    password: String(formData.get("password") ?? ""),
  });
  if (error) return { error: error.message };
  // Decision 134 (h): this login has a password; never blocks the sign-in.
  await markPasswordSet(supabase, signed.user?.user_metadata);
  // Decision 118: signing in with a verified email claims every plan paid for
  // under it (Home then shows "Your {plan} is ready"). Never blocks the sign-in.
  const slug = currentSlug();
  if (slug) {
    const { data: st } = await supabase.rpc("studio_by_slug", { p_slug: slug });
    const s = Array.isArray(st) ? st[0] : st;
    if (s?.id) await claimWaitingPlans(supabase, s.id);
  }
  // NOT redirect("/"): a server-action redirect to a member path renders the
  // STAFF app (the redirect-follow request loses the studio subdomain, so
  // middleware resolves the bare host as staff). The form does a full-document
  // navigation, which keeps the subdomain and re-runs the host->app rewrite.
  return { ok: true };
}

export async function signOut() {
  // Clears the session server-side and returns; the client navigates. A
  // server-action redirect() to a member path would render the STAFF app (the
  // redirect-follow loses the studio subdomain — see signIn), landing a
  // signed-out member on the staff login. <SignOut> does the navigation with a
  // full-document load instead.
  const supabase = createClient();
  await supabase.auth.signOut();
}

// Every failure reason book_class() can return, in the member's words. The gate
// itself lives in SQL and is not duplicated — REASONS just maps a code to a
// sentence. It lives in a plain module (not this "use server" file, which may
// only export async functions) so the checkout actions can share it.
import { REASONS } from "@/lib/booking-reasons";
import { RESERVATION_HOLD_RETAP } from "@/lib/reservation-hold";

export type BookResult = { ok: true; message: string } | { ok: false; message: string; reason?: string } | null;

export async function bookClass(_prev: BookResult, formData: FormData): Promise<BookResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const supabase = createClient();

  // The whole eligibility gate, payment source resolution, capacity check,
  // credit consumption and waitlist placement happen inside this one call,
  // in one transaction with the occurrence row locked. Nothing about that is
  // reimplemented on this side (CLAUDE.md).
  const { data, error } = await supabase.rpc("book_class", {
    p_occurrence_id: String(formData.get("occurrence_id") ?? ""),
    p_member_id: ctx.memberId,
    p_source: "member",
  });

  if (error) return { ok: false, message: error.message };

  const result = data as unknown as {
    booking_id: string | null;
    status: string | null;
    payment_source: string | null;
    waitlist_position: number | null;
    failure_reason: string | null;
  } | null;

  if (!result) return { ok: false, message: "No response from the booking function." };

  if (result.failure_reason) {
    // Decision 103(c): if this member is already HOLDING an unpaid reservation
    // on this class, a re-tap means "finish paying, or cancel the hold" — not
    // "you are already on the list". A hold reads as pending_payment in
    // member_pending_bookings; a genuinely-used free class does not.
    const occId0 = String(formData.get("occurrence_id") ?? "");
    const { data: held } = await supabase.rpc("member_pending_bookings", { p_studio_id: ctx.studioId });
    const heldRow = (held as { occurrence_id: string; status: string | null }[] | null)
      ?.find((p) => p.occurrence_id === occId0 && p.status === "pending_payment");
    if (heldRow) return { ok: false, message: RESERVATION_HOLD_RETAP };
    // Decision 88 (f): the reason travels with the sentence, so the Book list
    // can offer "Pay online" for pay_online / desk_pay_blocked / pay_first.
    return { ok: false, message: REASONS[result.failure_reason] ?? result.failure_reason,
             reason: result.failure_reason };
  }

  revalidateMember();

  if (result.status === "waitlisted") {
    return { ok: true, message: `You are #${result.waitlist_position} on the waitlist. No credit taken.` };
  }

  // A held seat is not a booking yet, and saying "Booked" would be a lie with
  // a fifteen-minute fuse on it — the sweep takes the seat back if the member
  // never finishes paying.
  if (result.status === "pending_payment") {
    return {
      ok: true,
      message: "We're holding your spot. Finish paying to confirm it.",
    };
  }

  // Decision 21 amendment (20 Oct 2026): a booking on a flex class not yet
  // decided lands "pending" — say so in plain words with the deadline, never a
  // generic "Booked" that hides that a confirmation is still coming. The
  // authoritative pending signal is member_pending_bookings (flex, uncommitted,
  // scheduled); a flex seat carries a deadline, so pending_until is set here.
  const occId = String(formData.get("occurrence_id") ?? "");
  const { data: pend } = await supabase.rpc("member_pending_bookings", { p_studio_id: ctx.studioId });
  const pendingRow = (pend as { occurrence_id: string; status: string | null; pending_until: string | null }[] | null)
    ?.find((p) => p.occurrence_id === occId && p.status === "booked");
  if (pendingRow) {
    const by = pendingRow.pending_until
      ? ` by ${fmtDeadlineShort(pendingRow.pending_until, ctx.timeZone, ctx.timeFormat)}`
      : "";
    return {
      ok: true,
      message: `You're booked. We'll email you${by} to confirm this class is going ahead. Nothing else to do.`,
    };
  }

  const paid =
    result.payment_source === "membership" ? "covered by your membership"
    : result.payment_source === "class_pack" ? "one class pack credit used"
    : result.payment_source === "comp" ? "complimentary"
    : "drop-in, payable at the studio";

  return { ok: true, message: `Booked, ${paid}.` };
}

// Decision 30 — a new member's first class is free. Its own action (not
// book_class): the seat is a comp booking recorded in the guest-pass ledger, so
// the waiver is chased at check-in, not gated at booking.
const FREE_FIRST_REASONS: Record<string, string> = {
  not_enabled: "This studio isn't offering a free first class right now.",
  already_had_free: "You've already had your free class here.",
  not_first: "This isn't your first class. It's a drop-in or covered by your plan.",
  missed: "Your free class was used when you missed it. Here are the plans.",
  // Decision 98: one free class per person (a same-person twin already had free).
  duplicate: "It looks like you've had a free class with us before. You can still book this one by paying.",
  peak_not_allowed: "Free classes aren't offered at peak times. You can still book this one paying.",
  flex_not_allowed: "Free first classes are core classes only. Pick a core class.",
  not_trial_class: "This class isn't open for free first classes. Pick another one.",
  free_first_closed_here: "This class isn't open to free first classes. Pick another one.",
  free_seats_full: "This class is full for free classes. Pick another one.",
  // Decision 133: a coach's own free first class joins, never leads.
  coach_join_first: "Coaches can join a class once a member has booked it.",
  coach_own_class: "You're teaching this class.",
  not_staffed_yet: "This class isn't open for booking yet.",
  class_full: "That class is full.",
  class_not_bookable: "That class can't be booked.",
  class_in_past: "That class has already started.",
  class_ended: "That class has already ended.",
  month_not_published: "That month's timetable isn't published yet.",
  outside_booking_window: "That class is further ahead than you can book yet.",
  past_booking_cutoff: "Booking has closed for that class.",
  not_authorised: "Please sign in to book.",
  not_found: "That class could not be found.",
};

export async function bookFirstFree(_prev: BookResult, formData: FormData): Promise<BookResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  // Decision 103: when the studio charges a reservation fee, a free class is held
  // through the reservation checkout, never booked at zero here. (The picker and
  // class page route to /reserve first; this is the belt for any other path.)
  if ((ctx.bootstrap?.free_first_reservation_fee_cents ?? 0) > 0
      && !(ctx.bootstrap?.fee_waived ?? false)) {
    return { ok: false, message: "This class needs a reservation fee to hold your spot. Open the class to reserve." };
  }
  const supabase = createClient();
  const { data, error } = await supabase.rpc("book_first_free", {
    p_occurrence_id: String(formData.get("occurrence_id") ?? ""),
  });
  if (error) return { ok: false, message: error.message };
  const r = data as unknown as { ok: boolean; reason?: string } | null;
  if (!r) return { ok: false, message: "No response." };
  if (!r.ok) return { ok: false, message: FREE_FIRST_REASONS[r.reason ?? ""] ?? "That didn't work. Please try again." };
  revalidateMember();
  return { ok: true, message: "Booked. Your first class is on us. See you there." };
}

// Decision 26 — the host brings a guest. Refusals are sentences.
const GUEST_REASONS: Record<string, string> = {
  not_enabled: "This studio doesn't offer guest passes.",
  bad_email: "That email doesn't look right. Check it and try again.",
  have_active_guest: "You already have a guest booked. You can invite another once they've come.",
  already_had_free: "That email has already had a free class here.",
  already_member: "That email is already a member here.",
  // Decision 98: the invited name matches an existing member who has had free.
  duplicate: "It looks like they already have an account with us. Ask them to sign in instead.",
  only_one_seat: "There's only one seat left, not enough for you and a guest.",
  class_full: "This class is full.",
  host_not_booked: "We couldn't book you into this class, so there's nothing to bring a guest to.",
  not_authorised: "Please sign in as a member to bring a guest.",
  not_found: "That class could not be found.",
  // Decision 26(c): the studio only lets members with a plan invite a guest.
  invite_needs_plan: "Guest invites are for members with a plan. Pick a plan to bring a friend.",
};

export async function bringGuest(_prev: BookResult, formData: FormData): Promise<BookResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const supabase = createClient();
  const { data, error } = await supabase.rpc("book_guest", {
    p_occurrence_id: String(formData.get("occurrence_id") ?? ""),
    p_guest_email: String(formData.get("guest_email") ?? ""),
    p_guest_first: String(formData.get("guest_first") ?? ""),
    p_guest_last: String(formData.get("guest_last") ?? ""),
  });
  if (error) return { ok: false, message: error.message };

  const r = data as unknown as { ok: boolean; reason?: string } | null;
  if (!r) return { ok: false, message: "No response." };
  if (!r.ok) {
    const reason = r.reason ?? "";
    // host_<code> means the host's own booking failed for that reason.
    const key = reason.startsWith("host_") && !GUEST_REASONS[reason] ? "host_not_booked" : reason;
    return { ok: false, message: GUEST_REASONS[key] ?? "That didn't work. Please try again." };
  }
  revalidateMember();
  return { ok: true, message: "Your guest is booked. We've emailed them to set up and sign the waiver." };
}

// Decision 90 (a): "Add a guest" books a friend's free first class, with the
// studio's reservation fee due online from the friend. Every check runs in
// book_friend, which returns the sentence to show.
export async function bringFriend(_prev: BookResult, formData: FormData): Promise<BookResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const supabase = createClient();
  const { data, error } = await supabase.rpc("book_friend", {
    p_occurrence_id: String(formData.get("occurrence_id") ?? ""),
    p_first: String(formData.get("first_name") ?? ""),
    p_last: String(formData.get("last_name") ?? ""),
    p_email: String(formData.get("email") ?? ""),
    p_mobile: String(formData.get("mobile") ?? "") || undefined,
  });
  if (error) return { ok: false, message: "That didn't work. Please try again." };
  const r = data as unknown as { ok: boolean; message?: string } | null;
  if (!r) return { ok: false, message: "No response." };
  if (r.ok) revalidateMember();
  return { ok: r.ok, message: r.message ?? (r.ok ? "Booked." : "That didn't work. Please try again.") };
}

// Decision 27 (amendment): the built-in free-first banner on /book is retired —
// a studio's own BANNER announcement is the message now, and the "Book — first
// class free" row buttons still carry the offer while a member is eligible. The
// old dismissFreeFirst action and its 'free_first_banner' key are gone;
// member_dismissals stays for future per-member keys.

/**
 * Decision 51 — dismiss the one-time "Add to your home screen" Home card. A
 * member_dismissals row (key 'install_card'), durable per member across devices
 * (the migration-166 pattern, not localStorage); the member self-inserts under
 * RLS. Idempotent — a second dismiss is a no-op.
 */
export async function dismissInstallCard(): Promise<{ ok: boolean }> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false };
  const supabase = createClient();
  const { error } = await supabase
    .from("member_dismissals")
    .upsert({ member_id: ctx.memberId, key: "install_card" }, { onConflict: "member_id,key" });
  if (error) return { ok: false };
  revalidatePath("/");
  return { ok: true };
}
// Decision 35 — member self check-in at the door. The client requests browser
// geolocation on the button press and sends whatever it gets; the geofence,
// window and waiver live in self_check_in(). Every refusal is a sentence.
// Decision 35 (d): the sentences live in lib/checkin-refusal.mjs, shared with
// the desk and the coach; the waiver and window refusals are reasons now.
export type CheckInResult = { ok: boolean; message: string } | null;

export async function selfCheckIn(
  bookingId: string, lat: number | null, lng: number | null, accuracy: number | null,
): Promise<CheckInResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const supabase = createClient();
  // null coordinates are sent as undefined, so the RPC falls to its own null
  // defaults; the server treats "no location supplied" as no_location.
  const { data, error } = await supabase.rpc("self_check_in", {
    p_booking_id: bookingId,
    p_lat: lat ?? undefined, p_lng: lng ?? undefined, p_accuracy_m: accuracy ?? undefined,
  });
  if (error) {
    if (error.code === "PT403") return { ok: false, message: "That's not your booking." };
    // The waiver-at-the-door (Decision 35): PT422 like a guest, pointing at the app.
    if (error.code === "PT422") return { ok: false, message: "Please sign the studio waiver in the app before checking in." };
    return { ok: false, message: error.message };
  }
  const r = data as unknown as CheckInAnswer;
  if (!r) return { ok: false, message: "No response." };
  if (!r.ok) return { ok: false, message: selfRefusal(r) };
  revalidateMember();
  return { ok: true, message: r.already ? "You're already checked in." : "You're checked in. See you in there." };
}

export async function dismissAnnouncement(id: string): Promise<void> {
  const ctx = await getMemberContext();
  if (!ctx) return;
  const supabase = createClient();
  await supabase.rpc("dismiss_announcement", { p_id: id });
  revalidateMember();
}

export async function signMyWaiver(_prev: BookResult, formData: FormData): Promise<BookResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("sign_waiver", {
    p_member_id: String(formData.get("member_id") ?? ctx.memberId),
  });
  if (error) return { ok: false, message: error.message };
  const r = data as unknown as { ok?: boolean } | null;
  if (!r?.ok) return { ok: false, message: "That didn't work. Please try again." };
  revalidateMember();
  return { ok: true, message: "Waiver signed." };
}


/** Every member screen shows some slice of the same booking state. */
function revalidateMember() {
  for (const p of ["/", "/book", "/history", "/account"]) revalidatePath(p);
}

export type ActionResult = { ok: boolean; message: string; phoneTaken?: boolean } | null;

/**
 * Decision 95 — the flex-rescue move. The member taps "Move me to this class"
 * in a rescue email, lands on the login-gated /move page, and this performs the
 * in-place move through the member-guarded move_booking. On success the page
 * reads the one line; on refusal, the reason sentence.
 */
export type MoveResult = { ok: boolean; message: string };
export async function moveMyBooking(bookingId: string, targetId: string): Promise<MoveResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Please sign in to move your booking." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("move_booking", {
    p_booking_id: bookingId, p_target_occurrence_id: targetId,
  });
  if (error) {
    return { ok: false, message: refusalSentence(null) };
  }
  const r = (data ?? {}) as { ok?: boolean; reason?: string; class_name?: string; day?: string; time?: string };
  if (!r.ok) return { ok: false, message: refusalSentence(r.reason) };
  revalidatePath("/"); revalidatePath("/book"); revalidatePath("/class");
  return { ok: true, message: moveResultLine({ class_name: r.class_name, day: r.day, time: r.time }) };
}

/**
 * Cancel, per Business Rules §3.1.
 *
 * The rule — before the cutoff the credit comes back, after it the credit is
 * used, and either way the seat is released — lives in cancel_booking(). This
 * turns its answer into a sentence, and says plainly when a credit did not
 * come back rather than leaving the member to notice a number that did not
 * move.
 */
export async function cancelBooking(_prev: ActionResult, formData: FormData): Promise<ActionResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const supabase = createClient();
  const { data, error } = await supabase.rpc("cancel_booking", {
    p_booking_id: String(formData.get("booking_id") ?? ""),
  });

  if (error) {
    if (error.code === "PT409") return { ok: false, message: "That booking has already been cancelled." };
    if (error.code === "PT403") return { ok: false, message: "That is not your booking." };
    return { ok: false, message: error.message };
  }

  const r = data as unknown as {
    status: string; credit_returned: boolean; reason: string | null; offer_made: boolean;
  } | null;
  if (!r) return { ok: false, message: "No response from the cancel function." };

  revalidateMember();

  // Decision 36 amendment: the seat-specific result, through the SAME helper the
  // class page reads for the before-the-tap line, so the two cannot drift. The
  // SQL `reason` and "Cancelled, inside the notice period." are retired from the
  // member app. seat_kind is posted by the Cancel button (defaults neutral for
  // the waitlist "Leave the list" form, which carries none).
  const late = r.status === "late_cancelled";
  const kinds = ["free", "credit", "unlimited", "drop_in"] as const;
  const sk = String(formData.get("seat_kind") ?? "");
  const seatKind: SeatKind = (kinds as readonly string[]).includes(sk) ? (sk as SeatKind) : "drop_in";
  return { ok: true, message: cancelResult({ seatKind, late, creditReturned: r.credit_returned }) };
}

/**
 * Accept or decline a waitlist offer.
 *
 * Accepting re-runs the whole eligibility gate through book_class(), because
 * a membership can lapse between joining a waitlist and a seat opening — §4.2
 * says so, and this does not shortcut it.
 */
export async function respondToOffer(_prev: ActionResult, formData: FormData): Promise<ActionResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const accept = String(formData.get("accept") ?? "") === "1";
  const supabase = createClient();
  const { data, error } = await supabase.rpc("respond_to_offer", {
    p_offer_id: String(formData.get("offer_id") ?? ""),
    p_accept: accept,
  });

  if (error) {
    if (error.code === "PT409") return { ok: false, message: "That offer has already been answered." };
    return { ok: false, message: error.message };
  }

  const r = (data ?? {}) as { ok?: boolean; accepted?: boolean; reason?: string };
  revalidateMember();

  if (r.ok === false) {
    return r.reason === "expired"
      ? { ok: false, message: "That offer ran out before you got to it. You are off the list for this one." }
      : { ok: false, message: REASONS[r.reason ?? ""] ?? "That seat could not be taken." };
  }
  return r.accepted
    ? { ok: true, message: "You are in. See you there." }
    : { ok: true, message: "No problem. The seat goes to the next person." };
}

export type ClaimState = { error: string } | { ok: true } | null;

/**
 * Take up an invite: account, profile and members.user_id, or none of it.
 *
 * The password never reaches this file's logic — claim_member_account() hashes
 * it in the same transaction that links the member, so there is no window in
 * which an account exists without the membership it was made for.
 */
export async function claimAccount(_prev: ClaimState, fd: FormData): Promise<ClaimState> {
  const token = String(fd.get("token") ?? "");
  const password = String(fd.get("password") ?? "");
  const fullName = String(fd.get("full_name") ?? "");

  if (password.length < 8) return { error: "Pick a password of at least 8 characters." };

  const supabase = createClient();
  const { data, error } = await supabase.rpc("claim_member_account", {
    p_token: token, p_password: password, p_full_name: fullName || undefined,
  });
  if (error) return { error: error.message };

  const r = data as unknown as { email: string | null; failure_reason: string | null } | null;
  if (!r) return { error: "No response from the server." };

  if (r.failure_reason) {
    const said: Record<string, string> = {
      invalid_token: "That link is not one of ours. Ask the studio for a new one.",
      token_used: "That link has already been used. If it wasn't you, ask the studio for a new one.",
      token_expired: "That link has expired. Ask the studio for a new one.",
      already_claimed: "There is already an account for this membership. Try signing in.",
      password_too_short: "Pick a password of at least 8 characters.",
    };
    return { error: said[r.failure_reason] ?? r.failure_reason };
  }

  // Sign them straight in — they have just proved they hold the invite.
  if (r.email) {
    await supabase.auth.signInWithPassword({ email: r.email, password });
  }
  // Client navigates: a server redirect to a member path renders the staff app.
  return { ok: true };
}

/**
 * After a self-signup, once the address is verified, attach the account to a
 * member record — or make one.
 *
 * The verification check is in claim_member_by_email(), not here. members is
 * unique on (studio_id, email), so an address names a person: linking before
 * the address is proven would hand their attendance and payments to anybody
 * who knew it. A check in this file would be a promise; a check in the
 * function is the rule.
 */
export async function finishSignup(_prev: ClaimState, fd: FormData): Promise<ClaimState> {
  const studioId = String(fd.get("studio_id") ?? "");
  const supabase = createClient();

  const { data, error } = await supabase.rpc("claim_member_by_email", { p_studio_id: studioId });
  if (error) return { error: error.message };

  const r = data as unknown as { failure_reason: string | null } | null;
  if (!r?.failure_reason) {
    // Decision 114: the marketing checkbox is ticked by default. Decision 114 (a)
    // (7): recorded on the CALLER'S OWN member row only. A table update by studio
    // is not that: RLS lets an owner, manager or front desk login write every
    // member of the studio.
    await supabase.rpc("member_answer_marketing", {
      p_studio_id: studioId, p_on: boxTicked(fd), p_source: "finish",
    });
    // Decision 110: an optional gift code entered at signup is redeemed now the
    // member exists. Best-effort — a bad code never blocks entry; they can redeem
    // it later under Account.
    const giftCode = String(fd.get("gift_code") ?? "").trim();
    if (giftCode) await supabase.rpc("gift_card_redeem", { p_code: giftCode });
  }
  if (r?.failure_reason) {
    const said: Record<string, string> = {
      email_not_verified: "Confirm your email first. We've sent you a link. Then come back and press this again.",
      already_claimed: "Someone has already set up an account for that email at this studio. Ask the studio if that wasn't you.",
      not_signed_in: "Sign in first.",
      no_such_studio: "That studio is not taking signups.",
    };
    return { error: said[r.failure_reason] ?? r.failure_reason };
  }

  revalidateMember();
  return { ok: true };
}

/**
 * Self-signup: create the account, Supabase sends the confirmation.
 *
 * Decision 41: the confirmation link must come back to THIS studio's own member
 * host, not the project-wide Site URL (which is one value for every studio, and
 * sent members confirming at reformcollective.studiior.app to the staff login).
 * emailRedirectTo is built per request from the member host, carrying the
 * signup page's own ?next (the embed passes /class/{id}); default "/".
 */
export async function signUp(_prev: ClaimState, fd: FormData): Promise<ClaimState> {
  const email = String(fd.get("email") ?? "").trim().toLowerCase();
  const password = String(fd.get("password") ?? "");
  const fullName = String(fd.get("full_name") ?? "").trim();
  const next = String(fd.get("next") ?? "/");

  if (!email) return { error: "We need an email address." };
  if (password.length < 8) return { error: "Pick a password of at least 8 characters." };

  const origin = currentMemberOrigin();
  const supabase = createClient();
  const { error } = await supabase.auth.signUp({
    email, password,
    options: {
      // Decision 134 (h): the password_set mark, so the set-a-password card never shows.
      // Decision 114 (a) (1): the news and offers answer, and the studio it was
      // given at; claim_member_by_email applies it when the member row is made.
      data: { full_name: fullName, password_set: true, ...marketingMetadata(fd, currentSlug()) },
      emailRedirectTo: origin ? buildAuthCallback(origin, next) : undefined,
    },
  });
  if (error) {
    return /already registered/i.test(error.message)
      ? { error: "There is already an account for that email. Try signing in instead." }
      : { error: error.message };
  }
  return { ok: true };
}

/**
 * Decision 84: send a password-reset link (same per-studio redirect as signUp).
 * The link returns to the studio's own /auth/callback, which establishes the
 * recovery session and hands off to the /reset page; the role travels so /reset
 * knows which login to return to. Always reports ok and never branches on the
 * result — the response is the same whether or not the address has an account.
 */
export async function requestPasswordReset(_prev: ClaimState, fd: FormData): Promise<ClaimState> {
  const email = String(fd.get("email") ?? "").trim().toLowerCase();
  const role = String(fd.get("role") ?? "");
  const outcome = requestOutcome(email);
  if ("error" in outcome) return outcome;

  const origin = currentMemberOrigin();
  const supabase = createClient();
  await supabase.auth.resetPasswordForEmail(email, {
    redirectTo: origin ? buildAuthCallback(origin, resetNext(role)) : undefined,
  });
  return { ok: true };
}

/**
 * Decision 84: set the new password from the recovery session the /reset page
 * runs in, then sign out EVERY OTHER session (scope 'others') so a cookie
 * elsewhere is dropped while this device stays signed in. Returns { ok } and
 * the client navigates to the role's login — a member server-action redirect
 * would render the STAFF app (see useAuthAction) — where ?reset=1 shows a
 * one-line acknowledgement.
 */
export async function completePasswordReset(_prev: ClaimState, fd: FormData): Promise<ClaimState> {
  const check = validateNewPassword(String(fd.get("password") ?? ""), String(fd.get("confirm") ?? ""));
  if ("error" in check) return check;

  const supabase = createClient();
  // Decision 134 (h): a finished reset writes the password_set mark too.
  const { error } = await supabase.auth.updateUser({
    password: String(fd.get("password") ?? ""), data: { password_set: true },
  });
  if (error) {
    return /session|jwt|logged|auth/i.test(error.message)
      ? { error: "This reset link has expired. Request a new one." }
      : { error: error.message };
  }
  await supabase.auth.signOut({ scope: "others" });
  return { ok: true };
}

/**
 * Email preferences.
 *
 * Five switches, one per opt-outable template. The three §12 events that always
 * send — a cancelled class, a substituted instructor, a failed payment — are not
 * here, because there is no switch for them and rendering one that silently did
 * nothing would be a lie told in a form control.
 *
 * Upsert rather than update: a member who has never opened this screen has no
 * row at all, and notification_wanted() reads a missing row as "everything on".
 * The first save is therefore an insert, and every later one an update.
 */
/**
 * Decision 114: the Account -> Emails marketing switch. Turning it on opts in
 * and clears any one-tap unsubscribe; turning it off opts out.
 */
export async function setMarketingConsent(on: boolean): Promise<{ ok: true } | { error: string }> {
  const supabase = createClient();
  const { error } = await supabase.rpc("member_set_marketing", { p_on: on });
  if (error) return { error: error.message };
  revalidateMember();
  return { ok: true };
}

/**
 * Decision 114 (a) (3): the answer to the one news and offers question on Home.
 * Their own row at this studio only; either answer means it is never asked again.
 */
export async function answerMarketing(on: boolean): Promise<{ ok: true } | { error: string }> {
  const ctx = await getMemberContext();
  if (!ctx) return { error: "Not signed in." };
  const { error } = await createClient().rpc("member_answer_marketing", {
    p_studio_id: ctx.studioId, p_on: on === true, p_source: "question",
  });
  if (error) return { error: "That did not save. Please try again." };
  revalidateMember();
  return { ok: true };
}

export async function updateEmailPreferences(
  _prev: string | null, formData: FormData,
): Promise<string | null> {
  const ctx = await getMemberContext();
  if (!ctx) return "Not signed in.";

  const supabase = createClient();
  const row = {
    member_id: ctx.memberId,
    studio_id: ctx.studioId,
    updated_at: new Date().toISOString(),
    booking_email: formData.get("booking_email") === "on",
    reminder_email: formData.get("reminder_email") === "on",
    waitlist_email: formData.get("waitlist_email") === "on",
    credit_expiry_email: formData.get("credit_expiry_email") === "on",
    milestone_email: formData.get("milestone_email") === "on",
  };

  // RLS refuses an UPDATE by making the row invisible, which PostgREST returns
  // as 200 and an empty array. Selecting back is how we know it saved.
  const { data, error } = await supabase
    .from("notification_preferences")
    .upsert(row, { onConflict: "member_id" })
    .select("member_id");

  if (error) return error.message;
  if (!data || data.length === 0) return "That did not save. Please try again.";

  revalidatePath("/settings");
  return "ok";
}

/**
 * The member's own profile.
 *
 * Writes straight to `members` under members_self_update, which is now bounded
 * by the trigger from migration 035: a member may change these fields and
 * nothing else. Before that trigger this same policy let a member sign their
 * own waiver and promote themselves to active, so the screen this action backs
 * would have been a form over a hole.
 */
export async function updateProfile(
  _prev: ActionResult, formData: FormData,
): Promise<ActionResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const supabase = createClient();
  const str = (k: string) => {
    const v = String(formData.get(k) ?? "").trim();
    return v === "" ? null : v;
  };

  // Decision 94: a phone number is required and stored as E.164. The PH-vs-other
  // rule is decided by the studio's own country, carried on the bootstrap.
  const phoneRaw = String(formData.get("phone") ?? "").trim();
  const phone = normalisePhone(ctx.bootstrap?.country, phoneRaw);
  if (phone === null) return { ok: false, message: PHONE_INVALID };

  // Decision 102: a phone belongs to one member per studio. member_set_phone is
  // a definer that checks for another live member with this number and writes
  // the phone; a member cannot read the other row under RLS, so it returns a
  // masked email for the refusal. It is the only member-side phone writer.
  const { data: ps, error: pe } = await supabase.rpc("member_set_phone", {
    p_member_id: ctx.memberId, p_phone: phoneRaw,
  });
  if (pe) {
    return pe.code === "PT403"
      ? { ok: false, message: "That is not something you can change here. Ask the studio." }
      : { ok: false, message: pe.message };
  }
  const pr = ps as unknown as { ok: boolean; reason?: string; masked_email?: string };
  if (!pr.ok) {
    if (pr.reason === "phone_taken") {
      return {
        ok: false,
        message: `This number is already on another account (${pr.masked_email ?? ""}). Sign in to that account instead, or message the studio.`,
        phoneTaken: true,
      };
    }
    return { ok: false, message: PHONE_INVALID };
  }

  // The sheet carries only the phone; the full details form carries scope=full.
  // Patch only the other fields the full form showed (the phone is already
  // written above). The sheet never clears a name or marketing choice it never
  // showed, because it carries no scope.
  const full = String(formData.get("scope") ?? "") === "full";
  if (full) {
    const ecName = str("emergency_name");
    const ecPhone = str("emergency_phone");
    const patch: TablesUpdate<"members"> = { updated_at: new Date().toISOString() };
    patch.preferred_name = str("preferred_name");
    // Stored as one object so it is either a usable contact or absent — a
    // name with no number is not somebody you can ring.
    patch.emergency_contact = ecName || ecPhone ? { name: ecName, phone: ecPhone } : null;

    const { data, error } = await supabase
      .from("members").update(patch).eq("id", ctx.memberId).select("id");
    if (error) {
      return error.code === "PT403" || /may change their own contact details/.test(error.message)
        ? { ok: false, message: "That is not something you can change here. Ask the studio." }
        : { ok: false, message: error.message };
    }
    if (!data || data.length === 0) return { ok: false, message: "That did not save. Please try again." };

    // Decision 114 (a) (2): changing the box is an answer; saving a new name with
    // the box as it was is not.
    const marketing = boxTicked(formData);
    const { data: me } = await supabase
      .from("members").select("marketing_opt_in").eq("id", ctx.memberId).maybeSingle();
    if (me && me.marketing_opt_in !== marketing) {
      const { error: mErr } = await supabase.rpc("member_answer_marketing", {
        p_studio_id: ctx.studioId, p_on: marketing, p_source: "profile",
      });
      if (mErr) return { ok: false, message: mErr.message };
    }
  }

  revalidatePath("/account");
  revalidatePath("/");
  revalidatePath("/book");
  return { ok: true, message: "Saved." };
}

/**
 * Their photograph.
 *
 * Into `member-avatars`, which is private, under a path whose first segment is
 * the member's own id — the storage policy joins that back to `members` and
 * checks the caller owns the row, so a member uploads their photograph and
 * nobody else's whatever this function does. `members.avatar_url` holds the
 * object PATH, not a URL: every read is signed at render.
 */
export async function uploadAvatar(
  _prev: ActionResult, formData: FormData,
): Promise<ActionResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const file = formData.get("avatar") as File | null;
  if (!file || file.size === 0) return { ok: false, message: "Choose a photo first." };
  if (file.size > 2_000_000) {
    return { ok: false, message: "That photo is over 2 MB. Most phones can export a smaller one." };
  }
  if (!["image/png", "image/jpeg", "image/webp"].includes(file.type)) {
    return { ok: false, message: "JPEG, PNG or WebP." };
  }

  const supabase = createClient();
  const ext = file.name.split(".").pop()?.toLowerCase() ?? "jpg";
  const path = `${ctx.memberId}/avatar-${Date.now()}.${ext}`;

  const { error } = await supabase.storage
    .from("member-avatars")
    .upload(path, file, { cacheControl: "31536000, immutable", upsert: false });
  if (error) {
    return /row-level security|Unauthorized/i.test(error.message)
      ? { ok: false, message: "That photo could not be saved to your account." }
      : { ok: false, message: error.message };
  }

  const { data, error: upErr } = await supabase
    .from("members").update({ avatar_url: path }).eq("id", ctx.memberId).select("id");
  if (upErr) return { ok: false, message: upErr.message };
  if (!data || data.length === 0) {
    return { ok: false, message: "The photo uploaded but your profile could not be updated." };
  }

  revalidatePath("/account");
  revalidatePath("/");
  return { ok: true, message: "Photo updated." };
}

/**
 * Send a member to Stripe Checkout, hosted, on the STUDIO's account.
 *
 * Direct charges with no application fee: the money lands in the studio's own
 * balance and Studiior never holds it. Card details never touch this server —
 * the member leaves for Stripe and comes back.
 *
 * Everything the webhook will need travels in metadata, including price_cents,
 * which is the price the member is agreeing to right now. §7.1 is that editing
 * a plan never reprices anyone already on it, so the snapshot has to be taken
 * here, at the moment of agreement, and not re-read from the plan later.
 */
export async function startCheckout(
  _prev: ActionResult, formData: FormData,
): Promise<ActionResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const kind = String(formData.get("kind") ?? "");
  const planId = String(formData.get("plan_id") ?? "");
  const bookingId = String(formData.get("booking_id") ?? "");

  const supabase = createClient();
  const { data: studio } = await supabase
    .from("studios").select("id, name, slug, currency, stripe_account_id")
    .eq("id", ctx.studioId).maybeSingle();

  if (!studio?.stripe_account_id) {
    return { ok: false, message: "This studio is not taking card payments yet." };
  }

  const { data: member } = await supabase
    .from("members").select("email, first_name").eq("id", ctx.memberId).maybeSingle();

  const origin = memberOrigin(studio.slug);
  let url: string | null = null;

  try {
    const s = stripeFor(studio.stripe_account_id);

    if (kind === "dropin") {
      // The seat is already held as pending_payment; this is only the money.
      const { data: booking } = await supabase
        .from("bookings")
        .select("id, status, class_occurrences(name)")
        .eq("id", bookingId).eq("member_id", ctx.memberId).maybeSingle();
      if (!booking || booking.status !== "pending_payment") {
        return { ok: false, message: "That hold has expired. Book the class again." };
      }

      const { data: price } = await supabase
        .from("membership_plans").select("price_cents, currency")
        .eq("studio_id", studio.id).eq("type", "drop_in").eq("status", "active")
        .order("sort_order").limit(1).maybeSingle();
      if (!price) {
        return { ok: false, message: "This studio has not set a drop-in price yet." };
      }

      const session = await s.checkout.sessions.create({
        mode: "payment",
        customer_email: member?.email ?? undefined,
        line_items: [{
          quantity: 1,
          price_data: {
            currency: (price.currency ?? studio.currency ?? "usd").toLowerCase(),
            unit_amount: price.price_cents,
            product_data: { name: booking.class_occurrences?.name ?? "Drop-in class" },
          },
        }],
        success_url: `${origin}/?paid=1`,
        cancel_url: `${origin}/book?cancelled=1`,
        metadata: {
          kind: "dropin",
          studio_id: studio.id,
          member_id: ctx.memberId,
          booking_id: bookingId,
          price_cents: String(price.price_cents),
        },
      });
      url = session.url;
    } else {
      const { data: plan } = await supabase
        .from("membership_plans")
        .select("id, name, type, price_cents, currency, billing_interval, billing_interval_count, sale_starts_at, sale_ends_at")
        .eq("id", planId).eq("studio_id", studio.id).eq("status", "active").maybeSingle();
      if (!plan) return { ok: false, message: "That plan is no longer on sale." };
      // Decision 132: the sale window, as the database refuses it everywhere else.
      const saleLine = saleRefusal(plan, ctx.timeZone, ctx.timeFormat);
      if (saleLine) return { ok: false, message: saleLine };

      const recurring = plan.type === "recurring";
      const session = await s.checkout.sessions.create({
        mode: recurring ? "subscription" : "payment",
        customer_email: member?.email ?? undefined,
        line_items: [{
          quantity: 1,
          price_data: {
            currency: (plan.currency ?? studio.currency ?? "usd").toLowerCase(),
            unit_amount: plan.price_cents,
            product_data: { name: plan.name },
            ...(recurring
              ? { recurring: {
                    interval: (plan.billing_interval ?? "month") as "day" | "week" | "month" | "year",
                    interval_count: plan.billing_interval_count ?? 1,
                  } }
              : {}),
          },
        }],
        success_url: `${origin}/account?paid=1`,
        cancel_url: `${origin}/account?cancelled=1`,
        metadata: {
          kind: "plan",
          studio_id: studio.id,
          member_id: ctx.memberId,
          plan_id: plan.id,
          // The snapshot. Taken now, never re-read from the plan later.
          price_cents: String(plan.price_cents),
        },
      });
      url = session.url;
    }
  } catch (e) {
    return { ok: false, message: e instanceof Error ? e.message : "Stripe refused that." };
  }

  if (!url) return { ok: false, message: "Stripe did not return a checkout link." };
  redirect(url);
}

/**
 * "I'll pay at the studio."
 *
 * Decision 16 makes an online provider optional for the studio; this makes it
 * optional for the member too. Somebody who does not want to type a card number
 * into a phone at 6am confirms their seat and settles at the counter, which is
 * what they would do at a studio with no provider at all.
 */
export async function payAtDesk(_prev: ActionResult, formData: FormData): Promise<ActionResult> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const supabase = createClient();
  const { error } = await supabase.rpc("choose_pay_at_desk", {
    p_booking_id: String(formData.get("booking_id") ?? ""),
  });
  if (error) {
    if (/Pay online to book this class/.test(error.message)) return { ok: false, message: "Pay online to book this class." };
    return /PT409/.test(error.message)
      ? { ok: false, message: "That hold has already been settled." }
      : { ok: false, message: error.message };
  }

  revalidateMember();
  return { ok: true, message: "You're booked in. Pay at the studio when you arrive." };
}

/**
 * Decision 134 (h): "Email me a sign-in link" on /login and /instructor/login.
 * Supabase sends its Magic Link email to an EXISTING login only
 * (shouldCreateUser false); the link returns through this studio's
 * /auth/callback to the page's own next (Decision 41). The answer is the same
 * whether or not the address has an account, and whatever Supabase says
 * (including its rate limit), so nothing about the address leaks.
 */
export async function sendSignInLink(_prev: ClaimState, fd: FormData): Promise<ClaimState> {
  const req = linkRequest(fd.get("email"));
  if ("error" in req) return req;
  const coach = String(fd.get("role") ?? "") === "instructor";
  const next = safeNext(String(fd.get("next") ?? (coach ? "/instructor" : "/")));
  const origin = currentMemberOrigin();
  if (!origin) return { ok: true };
  const supabase = createClient();
  await supabase.auth.signInWithOtp({
    email: req.email,
    options: { emailRedirectTo: buildAuthCallback(origin, next), shouldCreateUser: false },
  }).catch(() => null);
  return { ok: true };
}
