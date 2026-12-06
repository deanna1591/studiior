"use server";

import { refused, staffRefusal, type CheckInAnswer } from "@/lib/checkin-refusal";
import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { validateWeek, type Day } from "@/lib/availability";
import type { PostData } from "@/lib/schedule-post";

export type InstructorState = { error: string } | { ok: string } | null;

/**
 * Everything an instructor can DO, in one place.
 *
 * Every one of these is a function that already existed and already decided
 * who may call it — confirm_week, request_cover, apply_for_shift,
 * withdraw_from_shift, submit_availability. Nothing here is a second opinion
 * about a permission; the database refuses and this renders the sentence.
 *
 * WHAT IS DELIBERATELY ABSENT: there is no "release this class". Decision 18
 * overturned that edge of Decision 17 — staff always grant cover, however
 * urgent, and withdraw_from_shift() raises a cover request instead of clearing
 * the instructor. Decision 38's "Can't make it" is exactly that same path: the
 * class stays theirs until someone covers it; it never becomes open by itself.
 * A button that looked like self-release would be a button that lies.
 */
export async function confirmMyWeek(
  _prev: InstructorState, form: FormData,
): Promise<InstructorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("confirm_week", {
    p_instructor_id: String(form.get("instructor_id")),
    p_week_start: String(form.get("week_start")),
  });
  if (error) return { error: error.message };
  const r = (data ?? {}) as { confirmed?: number; skipped_cover?: number };
  revalidatePath("/instructor");
  revalidatePath("/instructor/schedule");
  return {
    ok: `${r.confirmed ?? 0} confirmed.` +
      (r.skipped_cover
        ? ` ${r.skipped_cover} left alone. You have asked for cover on ${r.skipped_cover === 1 ? "it" : "those"}.`
        : ""),
  };
}

/**
 * Decision 25. One press for the whole month. Classes they have asked cover
 * for are the flag, not an obstacle; the database says how many.
 */
export async function confirmMyMonth(
  _prev: InstructorState, form: FormData,
): Promise<InstructorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("confirm_month_roster", {
    p_instructor_id: String(form.get("instructor_id")),
    p_month: String(form.get("month")),
  });
  if (error) return { error: error.message };
  const r = (data ?? {}) as { classes?: number; cover_requested?: number };
  revalidatePath("/instructor");
  revalidatePath("/instructor/month");
  return {
    ok: `Confirmed: ${r.classes ?? 0} ${r.classes === 1 ? "class" : "classes"}.` +
      (r.cover_requested
        ? ` ${r.cover_requested} of ${r.cover_requested === 1 ? "them is" : "them are"} waiting on cover; the studio decides those.`
        : ""),
  };
}


export async function askForCover(
  _prev: InstructorState, form: FormData,
): Promise<InstructorState> {
  const reason = String(form.get("reason") ?? "").trim();
  if (!reason) return { error: "Say why, so the studio can decide." };
  // Decision 58: an optional "ask someone in particular". Empty = everyone.
  const asked = String(form.get("ask_instructor_id") ?? "").trim();
  const supabase = createClient();
  const { data, error } = await supabase.rpc("request_cover", {
    p_occurrence_id: String(form.get("occurrence_id")),
    p_reason: reason,
    p_ask_instructor_id: asked || undefined,
  });
  if (error) {
    const m = error.message;
    // FIX B: request_cover refuses a started class (PT422) even on a stale page.
    if (/already started/i.test(m)) return { error: "This class has started. Call the studio." };
    return { error: /PT400/.test(m) ? "That colleague cannot be asked to cover." : m };
  }
  revalidatePath("/instructor");
  revalidatePath("/instructor/month");
  revalidatePath("/instructor/schedule");
  const r = (data ?? {}) as { directed?: boolean };
  return {
    ok: r.directed
      ? "Asked. They confirm from their end, and the studio arranges it. You are still down to teach it until then."
      : "Asked. The studio decides. You are still down to teach it until they do.",
  };
}

/**
 * Decision 58 — the named colleague's "Confirm I'll cover". accept_cover reads
 * the request directed to them: final at once at an auto-accept studio, or
 * recorded for the studio to approve otherwise. The right sentence for each.
 */
export async function confirmCover(_prev: InstructorState, form: FormData): Promise<InstructorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("accept_cover", {
    p_occurrence_id: String(form.get("occurrence_id")),
  });
  if (error) {
    const m = error.message;
    return { error: /PT403/.test(m) ? "Somebody else was asked first."
      : /PT409/.test(m) ? "That cover has already been answered."
      : /PT422/.test(m) ? "That class is not open to take." : m };
  }
  const r = (data ?? {}) as { ok?: boolean; final?: boolean; reason?: string };
  if (!r.ok) return { error: r.reason === "instructor_busy" ? "You are already teaching then." : "That could not be arranged." };
  revalidatePath("/instructor"); revalidatePath("/instructor/shifts"); revalidatePath("/instructor/schedule");
  return { ok: r.final ? "Done. You're teaching it." : "Confirmed. The studio will approve it." };
}

/** Decision 58 — the named colleague's "Can't": it opens to everyone. */
export async function cantCover(_prev: InstructorState, form: FormData): Promise<InstructorState> {
  const supabase = createClient();
  const { error } = await supabase.rpc("decline_directed_cover", {
    p_request_id: String(form.get("request_id")),
  });
  if (error) {
    const m = error.message;
    return { error: /PT403/.test(m) ? "That cover was not directed to you."
      : /PT409/.test(m) ? "That cover has already been answered." : m };
  }
  revalidatePath("/instructor"); revalidatePath("/instructor/shifts");
  return { ok: "No problem. It's open to the rest of the team now." };
}

/**
 * Decision 45 — the month ahead, submitted from the phone.
 *
 * Same `submit_availability` the desktop calls, same draft/submit distinction,
 * same validator (lib/availability). The whole week is one payload — a
 * half-applied week silently changes who the scheduler thinks can teach — so it
 * posts as one JSON blob, never day by day. The database guards to the
 * instructor themselves; this is not a second opinion about that.
 */
export async function submitMyAvailability(
  _prev: InstructorState, form: FormData,
): Promise<InstructorState> {
  const instructorId = String(form.get("instructor_id") ?? "");
  const period = String(form.get("period_start") ?? "");
  const submit = String(form.get("submit") ?? "1") === "1";
  if (!instructorId || !period) return { error: "Nothing to send." };

  let days: Day[];
  try { days = JSON.parse(String(form.get("days") ?? "[]")) as Day[]; }
  catch { return { error: "That did not come through. Try again." }; }

  const bad = validateWeek(days);
  if (bad) return { error: bad };

  // Decision 18(d): specific dates ride in the same payload, one entry each.
  let dates: { date: string; off: boolean; from: string; to: string }[] = [];
  try { dates = JSON.parse(String(form.get("dates") ?? "[]")); }
  catch { return { error: "That did not come through. Try again." }; }
  const periodEnd = String(form.get("period_end") ?? "");
  const seen = new Set<string>();
  for (const d of dates) {
    if (!d.date) return { error: "Pick a date for each specific date." };
    if (d.date < period || (periodEnd && d.date > periodEnd)) return { error: "Each specific date must fall inside this month." };
    if (seen.has(d.date)) return { error: "Each date can be listed once." };
    seen.add(d.date);
    if (!d.off && !(d.to > d.from)) return { error: "A time must end after it starts." };
  }
  const payload = [
    ...days,
    ...dates.map((d) => (d.off ? { date: d.date, unavailable: true }
      : { date: d.date, ranges: [{ from: d.from, to: d.to }] })),
  ];

  const supabase = createClient();
  const { data, error } = await supabase.rpc("submit_availability", {
    p_instructor_id: instructorId,
    p_period_start: period,
    p_days: payload as never,
    p_submit: submit,
  });
  if (error) {
    const m = error.message;
    return {
      error: /PT403/.test(m) ? "That is not yours to change."
        : /PT409/.test(m) ? "That month is already approved. Ask the studio to reopen it."
        : /PT422/.test(m) ? m.replace(/^.*?:\s*/, "")
        : m,
    };
  }
  const r = (data ?? {}) as { ranges?: number };
  revalidatePath("/instructor/availability");
  revalidatePath("/instructor");
  return {
    ok: submit
      ? "Sent to the studio. You can still change it until they look at it."
      : `Saved as a draft: ${r.ranges ?? 0} time ${r.ranges === 1 ? "range" : "ranges"}. Nothing goes to the studio until you send it.`,
  };
}

export async function applyForShift(
  _prev: InstructorState, form: FormData,
): Promise<InstructorState> {
  const supabase = createClient();
  const { error } = await supabase.rpc("apply_for_shift", {
    p_occurrence_id: String(form.get("occurrence_id")),
    p_note: String(form.get("note") ?? "") || undefined,
  });
  if (error) return { error: error.message };
  // The class it applies to becomes 'pending_approval' and drops out of the
  // open-shifts list — so the list is NOT revalidated here, or the row (and its
  // confirmation) would unmount and the whole thing would read as "vanished".
  // My schedule and the "waiting on the studio" section pick it up on next load.
  revalidatePath("/instructor");
  revalidatePath("/instructor/schedule");
  return { ok: "asked" };
}

export type ClaimState =
  | { error: string }
  | { ok: string }
  | { overCap: { current: number; cap: number } }
  | null;

/**
 * Claiming (migration 149): the instructor claims an open class; staff approve.
 * apply_for_shift is the primitive — at a claiming studio it returns
 * {ok:false, reason} rather than raising for the soft/hard gates, so this reads
 * the payload rather than only `error`. Over the core cap it does not refuse
 * outright: it comes back over_cap with the numbers, and the caller offers "ask
 * anyway" (p_over_cap_ack), which records the flag for staff.
 */
export async function claimClass(_prev: ClaimState, form: FormData): Promise<ClaimState> {
  const supabase = createClient();
  const ack = String(form.get("over_cap_ack") ?? "") === "1";
  const { data, error } = await supabase.rpc("apply_for_shift", {
    p_occurrence_id: String(form.get("occurrence_id")),
    p_note: String(form.get("note") ?? "") || undefined,
    p_over_cap_ack: ack,
  });
  if (error) return { error: error.message };
  const r = (data ?? {}) as {
    ok?: boolean; reason?: string; current?: number; cap?: number; over_cap?: boolean;
  };
  if (r.ok) {
    revalidatePath("/instructor/shifts");
    revalidatePath("/instructor/schedule");
    revalidatePath("/instructor");
    // The class name/day/studio are the sheet's to say — it names them. This
    // flag only tells the sheet whether it went straight through or landed
    // over-cap.
    return { ok: r.over_cap ? "over_cap" : "asked" };
  }
  if (r.reason === "over_cap") return { overCap: { current: r.current ?? 0, cap: r.cap ?? 0 } };
  if (r.reason === "outside_validity")
    return { error: "That is outside the availability you have given us for that month. Send it in and the class opens up." };
  return { error: "That could not be claimed." };
}

/**
 * Auto-accept cover (156): an instructor takes an urgent, auto-acceptable cover.
 * The database checks qualified / valid / available / not-clashing and assigns
 * through move_occurrence — no staff approval, no cap (an urgent cover is not
 * hoarding a month). accept_cover returns {ok:false} with move's reason on a
 * clash, which can happen if two instructors race for it.
 */
export async function acceptCover(_prev: InstructorState, form: FormData): Promise<InstructorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("accept_cover", {
    p_occurrence_id: String(form.get("occurrence_id")),
  });
  if (error) {
    const m = error.message;
    return { error: /PT409/.test(m) ? "Somebody else has taken it, or it needs the studio to approve." : m };
  }
  const r = (data ?? {}) as { ok?: boolean; reason?: string };
  if (!r.ok) return { error: r.reason === "instructor_busy" ? "You are already teaching then." : "Somebody else has just taken it." };
  revalidatePath("/instructor");
  revalidatePath("/instructor/shifts");
  revalidatePath("/instructor/schedule");
  return { ok: "Taken. It is yours. The studio has been told." };
}

export async function withdrawApplication(
  _prev: InstructorState, form: FormData,
): Promise<InstructorState> {
  const supabase = createClient();
  // withdraw_application(), not withdraw_from_shift(): this is a PENDING
  // application on an open shift, where there is no assigned instructor —
  // withdraw_from_shift() requires being the one teaching it and refused here.
  const { error } = await supabase.rpc("withdraw_application", {
    p_occurrence_id: String(form.get("occurrence_id")),
  });
  if (error) return { error: error.message };
  revalidatePath("/instructor/shifts");
  revalidatePath("/instructor/schedule");
  revalidatePath("/instructor");
  return { ok: "Withdrawn. Your name is off it." };
}

/**
 * §8 gives an instructor check-in. It does NOT give them "correct a no-show"
 * or "create a walk-in booking", so neither exists here or on the screen.
 */
export async function checkInMember(
  _prev: InstructorState, form: FormData,
): Promise<InstructorState> {
  const supabase = createClient();
  const occurrenceId = String(form.get("occurrence_id"));
  // Decision 35 §4/§5: an instructor checking a member in is 'instructor', not
  // 'staff' (a human at the desk). The roster reads this as "Scanned". Decision
  // 75(f): the ONE check-in path — record_check_in inserts the check_in AND
  // flips the booking to 'attended', so finalisation never no-shows them.
  const { data, error } = await supabase.rpc("record_check_in", {
    p_booking_id: String(form.get("booking_id")),
    p_method: "instructor",
  });
  if (error) {
    if (error.code === "PT422") return { error: "They need to sign the studio waiver first." };
    return { error: error.message };
  }
  // Decision 35 (d): window and waiver refusals now come back as reasons.
  const res = data as CheckInAnswer;
  if (refused(res)) return { error: staffRefusal(res) };
  revalidatePath(`/instructor/roster/${occurrenceId}`);
  return { ok: "In." };
}

/**
 * Decision 35 §4 — the camera scan. Resolve the member's 8-char rotating code
 * (from their personal QR) against THIS occurrence via instructor_resolve_code
 * (guarded on the occurrence's own instructor or a manager, AND the window
 * open), then check them in with method='instructor' through the same
 * studio-staff policy the button uses — so the waiver trigger fires here too.
 * The typed-code box stays the always-works path; this is the fast path.
 */
export async function scanCheckIn(
  studioId: string, occurrenceId: string, code: string,
): Promise<InstructorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("instructor_resolve_code", {
    p_occurrence_id: occurrenceId, p_code: code,
  });
  if (error) {
    if (error.code === "PT403") return { error: "That's not your class." };
    if (error.code === "PT409") return { error: "The check-in window is closed for this class." };
    if (error.code === "PT402") return { error: "This studio isn't active right now." };
    if (error.code === "PT404") return { error: "That class could not be found." };
    return { error: error.message };
  }
  const rows = (data ?? []) as { member_id: string; first_name: string; last_name: string }[];
  if (rows.length === 0) return { error: "That code didn't match anyone booked into this class." };
  const m = rows[0];

  const { data: booking } = await supabase.from("bookings").select("id")
    .eq("occurrence_id", occurrenceId).eq("member_id", m.member_id)
    .in("status", ["booked", "attended"]).maybeSingle();
  if (!booking) return { error: `${m.first_name} isn't booked into this class.` };

  // Decision 75(f): the ONE check-in path — insert + flip booking to attended.
  const { data: res, error: insErr } = await supabase.rpc("record_check_in", {
    p_booking_id: booking.id, p_method: "instructor",
  });
  if (insErr) {
    if (insErr.code === "PT422") return { error: `${m.first_name} needs to sign the studio waiver first.` };
    return { error: insErr.message };
  }
  const r = res as CheckInAnswer;
  // Decision 35 (d): read the answer; a refusal is not "is in".
  if (refused(r)) return { error: staffRefusal(r, m.first_name) };
  revalidatePath(`/instructor/roster/${occurrenceId}`);
  if (r?.already) return { ok: `${m.first_name} is already in.` };
  return { ok: `${m.first_name} ${m.last_name} is in.` };
}


/**
 * Marks the instructor's in-app notifications read. Called when they open the
 * list; the bell counts what has arrived since. Idempotent.
 */
export async function markNotificationsRead(instructorId: string): Promise<void> {
  const supabase = createClient();
  await supabase.rpc("mark_instructor_notifications_read", { p_instructor_id: instructorId });
  revalidatePath("/instructor/notifications");
  revalidatePath("/instructor");
}

/**
 * Decision 28: the instructor checks themselves in for a class, so their pay is
 * released. One tap; the window and "your class" checks are in the function.
 */
export async function confirmClass(_prev: InstructorState, form: FormData): Promise<InstructorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("instructor_confirm_class", {
    p_occurrence_id: String(form.get("occurrence_id")),
  });
  if (error) return { error: error.message };
  const r = (data ?? {}) as { ok?: boolean };
  if (!r.ok) return { error: "That could not be confirmed." };
  revalidatePath("/instructor");
  revalidatePath("/instructor/schedule");
  return { ok: "Checked in. Your pay for this class is released." };
}

/**
 * Decision 38 — the instructor confirms a class the studio assigned them, or
 * asks for cover. "Confirm" and "Confirm all" set the confirmation; "Can't make
 * it" raises a cover request (Decision 18: the class stays theirs until someone
 * covers it, it never becomes open by itself). Every guard is in the function —
 * the wrong instructor is refused there, not here.
 */
export async function confirmAssignment(_prev: InstructorState, form: FormData): Promise<InstructorState> {
  const supabase = createClient();
  const { error } = await supabase.rpc("confirm_assignment", {
    p_occurrence_id: String(form.get("occurrence_id")),
  });
  if (error) return { error: error.message };
  revalidatePath("/instructor"); revalidatePath("/instructor/schedule");
  return { ok: "Confirmed." };
}

export async function confirmSeriesAssignments(_prev: InstructorState, form: FormData): Promise<InstructorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("confirm_series_assignments", {
    p_series_id: String(form.get("series_id")),
  });
  if (error) return { error: error.message };
  const r = (data ?? {}) as { confirmed?: number };
  revalidatePath("/instructor"); revalidatePath("/instructor/schedule");
  return { ok: `Confirmed ${r.confirmed ?? 0} ${r.confirmed === 1 ? "class" : "classes"}.` };
}

export async function declineAssignment(_prev: InstructorState, form: FormData): Promise<InstructorState> {
  const supabase = createClient();
  // Decision 18, unchanged: the class stays yours and a cover request is raised.
  const { error } = await supabase.rpc("withdraw_from_shift", {
    p_occurrence_id: String(form.get("occurrence_id")),
  });
  if (error) return { error: error.message };
  revalidatePath("/instructor"); revalidatePath("/instructor/schedule");
  return { ok: "Cover requested. The studio will arrange it. The class stays yours until it's covered." };
}

// ---------------------------------------------------------------------------
// Decision 81a — the desk, from the instructor's roster. Every one of these is
// scoped in SQL (instructor_scope: a published class that is theirs and is
// today); this layer only renders the reason. Payments are attributed to the
// instructor (recorded_by = auth.uid()).
// ---------------------------------------------------------------------------
export type WalkInAlt = { occurrence_id: string; name: string; start: string; seats_left: number };
export type WalkInResult =
  | { ok: true; seat: "free_first" | "plan" | "drop_in"; due_cents: number | null;
      new_member: boolean; checked_in: boolean; checkin_reason: string | null;
      booking_id: string; member_id: string }
  | { ok: false; reason: string; booking_id?: string; class_name?: string; when?: string;
      member_id?: string; new_member?: boolean; alternatives?: WalkInAlt[] };

export async function addWalkIn(
  occurrenceId: string, name: string, email: string, mobile: string,
): Promise<WalkInResult> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("add_walk_in", {
    p_occurrence: occurrenceId, p_name: name, p_email: email, p_mobile: mobile,
  });
  if (error) return { ok: false, reason: error.message };
  revalidatePath(`/instructor/roster/${occurrenceId}`);
  return data as unknown as WalkInResult;
}

/** Decision 129 (a): reopen a late class that did not fill, with its walk-in. */
export async function reopenForWalkIn(
  occurrenceId: string, name: string, email: string, mobile: string,
): Promise<WalkInResult> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("reopen_for_walk_in", {
    p_occurrence: occurrenceId, p_name: name, p_email: email, p_mobile: mobile,
  });
  if (error) return { ok: false, reason: error.message };
  revalidatePath(`/instructor/roster/${occurrenceId}`);
  revalidatePath("/instructor/schedule");
  return data as unknown as WalkInResult;
}

export type DeskResult = { ok: true } | { ok: false; reason: string };

export async function recordDeskDropinPaid(
  bookingId: string, occurrenceId: string, method: string, amountCents: number, reference: string,
): Promise<DeskResult> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("record_desk_dropin_paid", {
    p_booking: bookingId, p_method: method, p_amount_cents: amountCents, p_reference: reference,
  });
  if (error) return { ok: false, reason: error.message };
  const r = data as { ok: boolean; reason?: string } | null;
  if (!r?.ok) return { ok: false, reason: r?.reason ?? "That could not be recorded." };
  revalidatePath(`/instructor/roster/${occurrenceId}`);
  return { ok: true };
}

/** Decision 121: the member's unused credit, for "Use their credit" on the desk sale. */
export async function deskMemberCredit(occurrenceId: string, memberId: string): Promise<number> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("desk_member_credit", { p_occurrence: occurrenceId, p_member: memberId });
  if (error) return 0;
  return (data as number | null) ?? 0;
}

export async function sellPlanAtDesk(
  occurrenceId: string, memberId: string, planId: string, method: string, reference: string, useForToday: boolean,
  code?: string, creditCents?: number,
): Promise<DeskResult> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("sell_plan_at_desk", {
    p_occurrence: occurrenceId, p_member: memberId, p_plan: planId,
    p_method: method, p_reference: reference, p_use_for_today: useForToday,
    p_code: (code?.trim() || null) as string,
    p_credit_cents: creditCents && creditCents > 0 ? creditCents : undefined,
  });
  if (error) return { ok: false, reason: error.message };
  const r = data as { ok: boolean; reason?: string } | null;
  if (!r?.ok) return { ok: false, reason: r?.reason ?? "That could not be recorded." };
  revalidatePath(`/instructor/roster/${occurrenceId}`);
  return { ok: true };
}

export async function moveBookingHere(
  bookingId: string, targetOccurrenceId: string,
): Promise<DeskResult> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("move_booking_here", {
    p_booking: bookingId, p_target: targetOccurrenceId,
  });
  if (error) return { ok: false, reason: error.message };
  const r = data as { ok: boolean; reason?: string } | null;
  if (!r?.ok) return { ok: false, reason: r?.reason ?? "That could not be done." };
  revalidatePath(`/instructor/roster/${targetOccurrenceId}`);
  return { ok: true };
}

/**
 * Decision 85 — mark a bit of the Studio Guide as seen. 'intro' sets the
 * five-card intro seen (Got it), 'reset' un-marks it (Show the intro again),
 * any other value records a dismissed one-line hint. instructor_guide_mark
 * refuses a non-instructor; the flag is per person, so revalidate the screens
 * that read it.
 */
export async function markGuide(hint: string): Promise<void> {
  const supabase = createClient();
  await supabase.rpc("instructor_guide_mark", { p_hint: hint });
  revalidatePath("/instructor");
  revalidatePath("/instructor/me");
  revalidatePath("/instructor/schedule");
  revalidatePath("/instructor/pay");
}

// --- Decision 93 part (c): instructor posts ---------------------------------
// The instructor makes and shares posts of their OWN classes. The readers
// resolve the caller from auth (never a parameter) and refuse a non-instructor,
// so these actions pass no studio or instructor id. The brand kit is read-only
// (the studio owns it); there is no edit box and no style persistence.

/** The caller's own classes for the range, same shape as schedule_post_data
 *  (incl. spots_left and coach_photo). The coach arg is ignored — the coach is
 *  always the signed-in instructor, resolved from auth. */
export async function instructorSchedulePostData(
  from: string, to: string, _coach?: string | null,
): Promise<{ data?: PostData; error?: string }> {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(from) || !/^\d{4}-\d{2}-\d{2}$/.test(to)) return { error: "Bad dates." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("instructor_schedule_post_data", {
    p_from: from, p_to: to, p_core_only: false,
  });
  if (error) {
    return /PT403|instructor/i.test(error.message)
      ? { error: "Only instructors can make these posts." }
      : { error: error.message };
  }
  return { data: data as unknown as PostData };
}

/** Upload the Download copy of the post PNG into the instructor's own studio
 *  folder in post-images (the instructor insert policy). The studio comes from
 *  the page; the storage policy refuses any folder that is not the caller's. */
export async function instructorUploadPostImage(
  fd: FormData,
): Promise<{ ok?: true; path?: string; error?: string }> {
  const file = fd.get("file") as File | null;
  const studioId = String(fd.get("studio_id") ?? "");
  if (!file || file.size === 0) return { error: "Nothing to upload." };
  if (file.type !== "image/png") return { error: "PNG only." };
  if (file.size > 5_242_880) return { error: "That image is over 5 MB." };
  if (!/^[0-9a-f-]{36}$/i.test(studioId)) return { error: "Bad studio." };
  const supabase = createClient();
  const yyyymm = new Date().toISOString().slice(0, 7);
  const path = `${studioId}/${yyyymm}/post-${Date.now()}.png`;
  const { error } = await supabase.storage.from("post-images").upload(path, file, {
    upsert: false, contentType: "image/png",
  });
  if (error) {
    return /row-level security|Unauthorized/i.test(error.message)
      ? { error: "Your account cannot save posts." }
      : { error: error.message };
  }
  return { ok: true, path };
}

/** No-op: the instructor post has no Claude-edit background photo to sign, so
 *  the renderer never needs a signed URL. Kept so the shared component can call
 *  an injected signer uniformly. */
export async function instructorSignPostImage(_path: string): Promise<{ url?: string; error?: string }> {
  return {};
}

/* ===========================================================================
 * Decision 99 — Time off. The instructor blocks or clears their own dates.
 * previewTimeOff counts the classes a range contains so the sheet can warn
 * before saving; block/clear go through the DB functions, which refuse past
 * dates and a class too close to the swap cut-off.
 * ======================================================================== */
export async function previewTimeOff(
  from: string, to: string,
): Promise<{ count: number } | { error: string }> {
  if (!from || !to) return { count: 0 };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("instructor_time_off_classes", {
    p_from: from, p_to: to,
  });
  if (error) return { error: "That could not be checked." };
  return { count: (data ?? []).length };
}

function timeOffReason(error: { message: string }): string {
  if (/PT403/.test(error.message)) return "Only you can set your own time off.";
  if (/past/i.test(error.message)) return "Those dates are in the past.";
  if (/before the start/i.test(error.message)) return "The end date is before the start date.";
  if (/too soon to block/i.test(error.message)) return error.message.replace(/^.*?:\s*/, "");
  return error.message;
}

export async function blockTimeOff(
  form: FormData,
): Promise<{ ok: string } | { error: string }> {
  const from = String(form.get("from") ?? "");
  const to = String(form.get("to") ?? "") || from;
  const reason = String(form.get("reason") ?? "").trim();
  if (!from) return { error: "Pick a start date." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("instructor_block_dates", {
    p_from: from, p_to: to, p_reason: reason || undefined,
  });
  if (error) return { error: timeOffReason(error) };
  revalidatePath("/instructor/schedule");
  revalidatePath("/instructor");
  const r = data as { days: number; class_count: number; range: string };
  return {
    ok: r.class_count > 0
      ? `Saved. ${r.range} is blocked. The studio has been emailed to cover ${r.class_count} class${r.class_count === 1 ? "" : "es"}.`
      : `Saved. ${r.range} is blocked.`,
  };
}

export async function unblockTimeOff(
  from: string, to: string,
): Promise<{ ok: string } | { error: string }> {
  const supabase = createClient();
  const { error } = await supabase.rpc("instructor_unblock_dates", {
    p_from: from, p_to: to,
  });
  if (error) return { error: timeOffReason(error) };
  revalidatePath("/instructor/schedule");
  revalidatePath("/instructor");
  return { ok: "Removed. You are available on those days again." };
}

// ---------------------------------------------------------------------------
// Decision 100 amendment (b): the instructor late-adds a member to the class
// they are teaching. staff_booking_options / staff_book_member now allow the
// class's own instructor; members are read under members_staff_read.
// ---------------------------------------------------------------------------
import type { BookOption, BookOptions, BookResult, MemberHit } from "@/app/staff/members/book-actions";
import { REASONS } from "@/lib/booking-reasons";
import { fullName } from "@/lib/full-name";
import type { Json } from "@/lib/database.types";

export async function instructorBookingOptions(
  memberId: string, occurrenceId: string,
): Promise<BookOptions> {
  const supabase = createClient();
  const { data } = await supabase.rpc("staff_booking_options", {
    p_member_id: memberId, p_occurrence_id: occurrenceId,
  });
  return (data as unknown as BookOptions) ?? null;
}

export async function instructorBookMember(
  memberId: string, occurrenceId: string, source: BookOption, note: string | null,
): Promise<BookResult> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("staff_book_member", {
    p_member_id: memberId, p_occurrence_id: occurrenceId,
    p_source: source as unknown as Json, p_note: note ?? undefined,
  });
  if (error) {
    return { error: /PT403/.test(error.message)
      ? "You can only add a member to a class you are teaching."
      : error.message };
  }
  const r = data as unknown as { ok: boolean; reason?: string; source?: string; member_first?: string };
  if (!r.ok) {
    const name = r.member_first ? `${r.member_first}: ` : "";
    const sentence = (r.reason && REASONS[r.reason]) || "That could not be booked.";
    return { error: `${name}${sentence}` };
  }
  revalidatePath(`/instructor/roster/${occurrenceId}`);
  return { ok: true, source: r.source ?? "a booking" };
}

export async function instructorSearchMembers(
  occurrenceId: string, term: string,
): Promise<MemberHit[]> {
  const t = term.trim();
  if (t.length < 2) return [];
  const supabase = createClient();
  const { data: occ } = await supabase
    .from("class_occurrences").select("studio_id").eq("id", occurrenceId).maybeSingle();
  if (!occ) return [];
  const { data } = await supabase
    .from("members")
    .select("id, first_name, last_name, email")
    .eq("studio_id", occ.studio_id)
    .is("deleted_at", null)
    .or(`first_name.ilike.%${t}%,last_name.ilike.%${t}%,email.ilike.%${t}%`)
    .limit(20);
  return (data ?? []).map((m) => ({
    id: m.id, name: fullName(m.first_name, m.last_name), email: m.email,
  }));
}

/**
 * Decision 18(d): after a month is approved, a coach changes a single date
 * through the Time off sheet. "Different hours" writes a standalone dated row
 * with those hours (set_availability_exception, own-subject guarded), which wins
 * over everything for that date. Clearing it removes only that standalone row.
 */
export async function setDateHours(
  instructorId: string, date: string, from: string, to: string, reason: string,
): Promise<{ ok: string } | { error: string }> {
  if (!date) return { error: "Pick a date." };
  if (!(to > from)) return { error: "A time must end after it starts." };
  const supabase = createClient();
  const { error } = await supabase.rpc("set_availability_exception", {
    p_instructor_id: instructorId, p_date: date,
    p_ranges: [{ from, to }] as never, p_note: reason.trim() || undefined,
  });
  if (error) return { error: timeOffReason(error) };
  revalidatePath("/instructor/me");
  revalidatePath("/instructor/schedule");
  return { ok: `Saved. Your hours on that date are ${from} to ${to}.` };
}

export async function clearDateHours(
  instructorId: string, date: string,
): Promise<{ ok: string } | { error: string }> {
  const supabase = createClient();
  const { error } = await supabase.rpc("clear_availability_exception", {
    p_instructor_id: instructorId, p_date: date,
  });
  if (error) return { error: timeOffReason(error) };
  revalidatePath("/instructor/me");
  return { ok: "Removed. That date follows your usual hours again." };
}
