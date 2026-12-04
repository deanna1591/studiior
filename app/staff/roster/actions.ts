"use server";

import { formatMoney } from "@/lib/plans";
import { flexAfterCutoffLine } from "@/lib/flex-copy";
import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";

export type OpenShiftState =
  | { ok: true; message: string }
  | { ok: false; message: string }
  | null;

/**
 * Take an instructor off a class and publish it as an open shift.
 *
 * open_shift() clears the instructor, keeps the class bookable, tells the
 * instructor removed (or reports they have no login), and audits it. The
 * class stays exactly where it is on the calendar; only its staffing changes.
 */
export async function openShift(_prev: OpenShiftState, fd: FormData): Promise<OpenShiftState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const reason = String(fd.get("reason") ?? "").trim();
  if (!reason) return { ok: false, message: "Say why — the instructor gets this, and it goes on the record." };

  const supabase = createClient();
  const { data, error } = await supabase.rpc("open_shift", {
    p_occurrence_id: occurrenceId, p_reason: reason,
  });
  if (error) return { ok: false, message: error.message };

  const r = data as unknown as {
    ok: boolean; reason?: string; removed_instructor: string;
    removed_notified: boolean; removed_uncontactable: boolean;
  };
  if (!r.ok) return { ok: false, message: r.reason ?? "That could not be done." };

  revalidatePath(`/roster/${occurrenceId}`);
  revalidatePath("/schedule");
  const tail = r.removed_uncontactable
    ? ` ${r.removed_instructor} has no login, so tell them yourself.`
    : ` ${r.removed_instructor} has been told.`;
  return { ok: true, message: `Opened as a shift.${tail} Qualified instructors are emailed shortly.` };
}

export type AssignState =
  | { ok: true; message: string }
  | { ok: false; message: string }
  | null;

/**
 * Assign an instructor to an unstaffed class, from the class itself.
 *
 * Through move_occurrence() — the same gate a drag uses — so it gets the same
 * validation: the validity-window hard refusal (they have not agreed to work
 * that date), the room/instructor clash, the availability warning. No time
 * changes, so nobody booked is emailed; move_occurrence only mails on a time
 * move, and the confirm flag is passed because assigning to a class with
 * members booked would otherwise ask a question that has no email behind it.
 */
export async function assignInstructor(_prev: AssignState, fd: FormData): Promise<AssignState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const instructorId = String(fd.get("instructor_id") ?? "");
  if (!instructorId) return { ok: false, message: "Pick who is teaching it." };

  const supabase = createClient();
  const { data, error } = await supabase.rpc("move_occurrence", {
    p_occurrence_id: occurrenceId,
    p_instructor_id: instructorId,
    // Assigning to a previously-open class emails nobody (no time change), so
    // the members-booked confirmation has nothing to confirm — pass it.
    p_confirm: true,
  });
  if (error) {
    const m = error.message;
    return {
      ok: false,
      message: /PT403/.test(m) ? "Only owners and managers assign classes."
        : /PT402/.test(m) ? "This studio's Studiior subscription is not active."
        : m,
    };
  }

  const r = data as unknown as {
    ok: boolean; reason?: string;
    blocked_by?: { who?: string | null; on?: string | null; name?: string | null; at?: string | null } | null;
  };
  if (!r.ok) {
    const b = r.blocked_by;
    const msg =
      r.reason === "outside_availability_dates"
        ? `${b?.who ?? "They"} have not agreed to work on ${b?.on ?? "that date"} — that is dates they never agreed to, not hours, so it cannot be assigned here.`
      : r.reason === "instructor_busy"
        ? `They are already teaching ${b?.name ?? "another class"}${b?.at ? ` at ${b.at}` : ""}.`
      : r.reason === "room_busy"
        ? "The room is in use then."
      : "That could not be assigned.";
    return { ok: false, message: msg };
  }

  revalidatePath(`/roster/${occurrenceId}`);
  revalidatePath("/schedule");
  revalidatePath("/");
  return { ok: true, message: "Assigned. They are teaching this class now." };
}

/**
 * Swap a class's instructor for another, from the calendar's popover.
 *
 * reassign_occurrence() goes through move_occurrence() — the same gate as a drag
 * (validity window hard, room/double-booking, availability warning) — and tells
 * BOTH instructors: the one swapped in (move_occurrence's assigned notice) and
 * the one swapped out (its own removal notice), both publication-gated.
 */
export async function reassignInstructor(_prev: AssignState, fd: FormData): Promise<AssignState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const instructorId = String(fd.get("instructor_id") ?? "");
  if (!instructorId) return { ok: false, message: "Pick who is teaching it." };

  const supabase = createClient();
  const { data, error } = await supabase.rpc("reassign_occurrence", {
    p_occurrence_id: occurrenceId, p_instructor_id: instructorId,
  });
  if (error) {
    const m = error.message;
    return {
      ok: false,
      message: /PT403/.test(m) ? "Only owners and managers change the timetable."
        : /PT402/.test(m) ? "This studio's Studiior subscription is not active."
        : m,
    };
  }

  const r = data as unknown as {
    ok: boolean; reason?: string; new_instructor?: string;
    removed_instructor?: string | null; removed_uncontactable?: boolean;
    blocked_by?: { who?: string | null; on?: string | null; name?: string | null; at?: string | null } | null;
  };
  if (!r.ok) {
    const b = r.blocked_by;
    const msg =
      r.reason === "outside_availability_dates"
        ? `${b?.who ?? "They"} have not agreed to work on ${b?.on ?? "that date"} — that is dates they never agreed to, not hours, so it cannot be assigned here.`
      : r.reason === "instructor_busy"
        ? `They are already teaching ${b?.name ?? "another class"}${b?.at ? ` at ${b.at}` : ""}.`
      : r.reason === "room_busy"
        ? "The room is in use then."
      : "That could not be reassigned.";
    return { ok: false, message: msg };
  }

  revalidatePath(`/roster/${occurrenceId}`);
  revalidatePath("/schedule");
  revalidatePath("/");
  const tail = r.removed_uncontactable
    ? ` ${r.removed_instructor} has no login, so tell them yourself.`
    : r.removed_instructor ? ` ${r.removed_instructor} has been told.` : "";
  return { ok: true, message: `${r.new_instructor} is teaching it now.${tail}` };
}

export type RepublishState = { ok: boolean; message: string } | null;

/**
 * "Put it out to instructors again." An unstaffed class is already an open
 * shift and qualified instructors were emailed once; this clears the alert
 * latch so the next sweep re-solicits them — the honest action for a gap
 * nobody has applied for yet.
 */
export async function republishShift(_prev: RepublishState, fd: FormData): Promise<RepublishState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const occurrenceId = String(fd.get("occurrence_id") ?? "");

  const supabase = createClient();
  const { data, error } = await supabase.rpc("republish_open_shift", { p_occurrence_id: occurrenceId });
  if (error) {
    const m = error.message;
    return {
      ok: false,
      message: /PT403/.test(m) ? "Only owners and managers open a shift to instructors."
        : /PT409/.test(m) ? m.replace(/^.*?:\s*/, "")
        : m,
    };
  }
  const r = data as unknown as { ok?: boolean; qualified_contactable?: number } | null;
  if (!r?.ok) return { ok: false, message: "That could not be done." };

  revalidatePath(`/roster/${occurrenceId}`);
  const n = r.qualified_contactable ?? 0;
  return {
    ok: true,
    message: n > 0
      ? `Out to instructors. ${n} qualified instructor${n === 1 ? "" : "s"} with a login will be emailed shortly.`
      : "Out to instructors — but none of your qualified instructors have a login, so tell them yourself.",
  };
}

export type PaperWaiverState =
  | { ok: true; message: string }
  | { ok: false; message: string }
  | null;

/**
 * Decision 26 — front desk records a guest's waiver signed ON PAPER at the door.
 * Through record_document, so it is a real filed document (auditable), and that
 * confirms the guest's pass and clears the check-in gate — the studio hands an
 * unsigned guest a form rather than sending them home.
 */
export async function recordPaperWaiver(_prev: PaperWaiverState, fd: FormData): Promise<PaperWaiverState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const memberId = String(fd.get("member_id") ?? "");
  const occurrenceId = String(fd.get("occurrence_id") ?? "");

  const supabase = createClient();
  const { data, error } = await supabase.rpc("record_document", {
    p_member_id: memberId,
    p_kind: "waiver",
    p_filename: "Paper waiver (signed at the desk)",
    p_storage_path: `guest-paper-waiver/${memberId}/${Date.now()}`,
    p_note: "Signed on paper at the front desk.",
    p_signed_at: new Date().toISOString(),
  });
  if (error) return { ok: false, message: error.message };
  const r = data as unknown as { ok?: boolean } | null;
  if (!r?.ok) return { ok: false, message: "That could not be recorded." };

  revalidatePath(`/roster/${occurrenceId}`);
  return { ok: true, message: "Waiver recorded — you can check them in now." };
}

export type ReleasePayState = { ok: boolean; message: string } | null;

/**
 * Decision 28: a manager releases a held pay record on the instructor's behalf,
 * with a reason (audited). For when the instructor taught and forgot to tap.
 */
export async function releasePay(_prev: ReleasePayState, fd: FormData): Promise<ReleasePayState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const reason = String(fd.get("reason") ?? "").trim();
  if (!reason) return { ok: false, message: "Say why — the instructor did the work, and this goes on the record." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("confirm_class_for_pay", { p_occurrence_id: occurrenceId, p_reason: reason });
  if (error) return { ok: false, message: error.message };
  const r = data as unknown as { ok?: boolean } | null;
  if (!r?.ok) return { ok: false, message: "That could not be released." };
  revalidatePath(`/roster/${occurrenceId}`);
  return { ok: true, message: "Released. The instructor's pay for this class is confirmed." };
}

export type ForceCommitState =
  | { ok: true; message: string }
  | { ok: false; message: string }
  | null;

/**
 * Decision 22 — "Run anyway": make a flex (or a high-minimum core) class run
 * even though it is below its minimum. force_commit_occurrence sets the latch
 * (committed_at), so the cutoff evaluator leaves it scheduled and the instructor
 * is paid at the headcount rate. Owner/manager only (the RPC enforces PT403),
 * reason required (PT422), already-committed refused (PT409).
 *
 * Decision 72(b): force_commit_occurrence itself queues the core_committed notice
 * to the assigned instructor (if they have a login) after the commit, so the
 * instructor is told the class is confirmed — no notification work is owed here.
 */
export async function forceCommit(_prev: ForceCommitState, fd: FormData): Promise<ForceCommitState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const reason = String(fd.get("reason") ?? "").trim();
  if (!reason) return { ok: false, message: "Say why — this runs a class below its minimum, and it goes on the record." };

  const supabase = createClient();
  const { data, error } = await supabase.rpc("force_commit_occurrence", {
    p_occurrence_id: occurrenceId, p_reason: reason,
  });
  if (error) {
    const m = error.message || "";
    if (/PT403/.test(m)) return { ok: false, message: "Owners and managers only." };
    if (/PT409/.test(m)) return { ok: false, message: "This class is already confirmed to run." };
    if (/PT422/.test(m)) return { ok: false, message: "Say why — this goes on the record." };
    return { ok: false, message: m };
  }
  const r = data as unknown as { ok?: boolean } | null;
  if (!r?.ok) return { ok: false, message: "That could not be done." };

  revalidatePath(`/roster/${occurrenceId}`);
  revalidatePath("/schedule");
  return { ok: true, message: "Confirmed to run. It will go ahead even below its minimum." };
}

export type FreeFirstState =
  | { ok: true; effectiveOpen: boolean; override: "open" | "closed" | null; why: string; reason: string | null }
  | { ok: false; message: string }
  | null;

/**
 * Decision 30 amendment (b): open or close THIS class to free first classes,
 * overriding the studio-wide core-only rule and the per-series switch. value is
 * 'open' | 'closed' | '' (clear → follow studio rules). set_free_first_override
 * is the boundary (front desk and up); refusals come back as reasons.
 */
export async function setFreeFirstOverride(_prev: FreeFirstState, fd: FormData): Promise<FreeFirstState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const raw = String(fd.get("value") ?? "");
  const value = raw === "open" || raw === "closed" ? raw : null;

  const supabase = createClient();
  const { data, error } = await supabase.rpc("set_free_first_override", {
    p_occurrence_id: occurrenceId, p_value: value ?? undefined,
  });
  if (error) {
    if (error.code === "PT403") return { ok: false, message: "Only owners, managers and front desk set this." };
    return { ok: false, message: error.message };
  }
  const r = data as unknown as { ok: boolean; reason?: string; effective_open?: boolean; override?: "open" | "closed" | null; why?: string } | null;
  if (!r?.ok) {
    const msg = r?.reason === "past_class" ? "This class has already started."
      : r?.reason === "cancelled" ? "This class is cancelled."
      : "That could not be set.";
    return { ok: false, message: msg };
  }
  // The control lives in the Schedule popup now (Decision 30 (b) follow-up), so
  // the week's "Trials" marker must refresh; the roster path stays harmless.
  revalidatePath("/schedule");
  revalidatePath(`/roster/${occurrenceId}`);
  return {
    ok: true, effectiveOpen: !!r.effective_open, override: r.override ?? null,
    why: r.why ?? "rules", reason: null,
  };
}

export type VisibilityState =
  | { ok: true; hidden: boolean }
  | { ok: false; message: string }
  | null;

/**
 * Decision 91: hide or show THIS class to members. visible=false takes it off the
 * member side (Book tab, public timetable, nudges, new bookings) without
 * cancelling it; a member already booked keeps it. set_occurrence_visibility is
 * the boundary — owners and managers only (front desk and instructors cannot).
 * Audited; no email is sent.
 */
export async function setVisibility(_prev: VisibilityState, fd: FormData): Promise<VisibilityState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const visible = String(fd.get("visible") ?? "") === "1";

  const supabase = createClient();
  const { data, error } = await supabase.rpc("set_occurrence_visibility", {
    p_occurrence_id: occurrenceId, p_visible: visible,
  });
  if (error) {
    if (error.code === "PT403") return { ok: false, message: "Only owners and managers hide a class from members." };
    return { ok: false, message: error.message };
  }
  const r = data as unknown as { ok: boolean; reason?: string; hidden_from_members?: boolean } | null;
  if (!r?.ok) {
    return { ok: false, message: r?.reason === "no_such_class" ? "That class no longer exists." : "That could not be set." };
  }
  revalidatePath("/schedule");
  revalidatePath(`/roster/${occurrenceId}`);
  return { ok: true, hidden: !!r.hidden_from_members };
}

export type ConvertFreeState = { ok: true; message: string } | { ok: false; message: string } | null;

/**
 * Decision 30 amendment (c): convert a live unpaid drop-in into the member's free
 * first class, in place. convert_booking_to_free_first is the boundary (owner or
 * manager); it re-checks everything and refuses as a reason. The eligibility
 * reasons come back as the helper's codes, mapped here to a sentence.
 */
export async function convertToFreeFirst(_prev: ConvertFreeState, fd: FormData): Promise<ConvertFreeState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const bookingId = String(fd.get("booking_id") ?? "");
  const occurrenceId = String(fd.get("occurrence_id") ?? "");

  const supabase = createClient();
  // Decision 103 (k): the fee choice (sent only when the sheet showed the fee).
  const feeChoice = String(fd.get("fee_choice") ?? "");
  const feeNote = String(fd.get("fee_note") ?? "").trim();
  const { data, error } = await supabase.rpc("convert_booking_to_free_first", {
    p_booking_id: bookingId,
    ...(feeChoice === "due" || feeChoice === "waive" ? { p_fee_choice: feeChoice } : {}),
    ...(feeNote ? { p_fee_note: feeNote } : {}),
  });
  if (error) {
    if (error.code === "PT403") return { ok: false, message: "Only owners and managers can do this." };
    return { ok: false, message: error.message };
  }
  const r = data as unknown as { ok: boolean; reason?: string } | null;
  if (!r?.ok) {
    const reason = r?.reason ?? "";
    const msg =
      reason === "booking is paid" ? "This booking is already paid."
      : reason === "booking is cancelled" ? "This booking is cancelled."
      : reason === "not a drop-in booking" ? "That is not a drop-in booking."
      : reason === "class is not open to first-timers" ? "This class is not open to first-timers."
      : reason === "already_had_free" || reason === "already_member" ? "This member has already used their free class."
      : reason === "not_first" ? "This member is not a first-timer here."
      : reason === "missed" ? "This member missed their free class."
      : reason === "not_enabled" ? "Free first classes are not turned on."
      : reason === "fee_choice_required" ? "Choose whether the reservation fee is due or waived."
      : "That could not be done.";
    return { ok: false, message: msg };
  }

  revalidatePath(`/roster/${occurrenceId}`);
  return { ok: true, message: "Done — this is now their free first class." };
}

// ===========================================================================
// Decision 92 — rebook a member from the roster.
// ===========================================================================
export type RebookClass = {
  id: string; startsAt: string; name: string;
  instructorFirst: string | null; seatsLeft: number; tier: string | null; hidden: boolean;
};
export type RebookOptions = {
  firstName: string; sourceId: string; tz: string; timeFormat: string; classes: RebookClass[];
};

/** The classes a member can be rebooked into: the studio's scheduled, future
 *  classes over the next ~60 days (the source class excluded). Reuses
 *  schedule_range (staff) + the studio's instructor names. */
export async function rebookOptions(bookingId: string): Promise<RebookOptions | { error: string }> {
  const ctx = await getStaffContext();
  if (!ctx) return { error: "You are not signed in." };
  const supabase = createClient();

  const { data: b } = await supabase
    .from("bookings")
    .select("id, occurrence_id, members(first_name, preferred_name)")
    .eq("id", bookingId).maybeSingle();
  if (!b) return { error: "That booking no longer exists." };
  const bm = b as unknown as { occurrence_id: string; members: { first_name: string | null; preferred_name: string | null } | null };

  const today = new Date().toLocaleDateString("en-CA", { timeZone: ctx.timeZone });
  const to = new Date(Date.now() + 60 * 864e5).toLocaleDateString("en-CA", { timeZone: ctx.timeZone });

  const [{ data: rows }, { data: instr }] = await Promise.all([
    supabase.rpc("schedule_range", { p_studio_id: ctx.studioId, p_from: today, p_to: to }),
    supabase.from("instructors").select("id, display_name").eq("studio_id", ctx.studioId),
  ]);
  const first = new Map((instr ?? []).map((i) => [i.id, (i.display_name ?? "").trim().split(/\s+/)[0] || null]));
  const now = Date.now();
  const classes: RebookClass[] = ((rows ?? []) as any[])
    .filter((r) => r.occ_status === "scheduled" && r.occ_id !== bm.occurrence_id && new Date(r.starts_at).getTime() > now)
    .map((r) => ({
      id: r.occ_id as string,
      startsAt: r.starts_at as string,
      name: (r.occ_name as string) || "Class",
      instructorFirst: r.occ_instructor_id ? (first.get(r.occ_instructor_id) ?? null) : null,
      seatsLeft: Math.max(0, (r.occ_capacity ?? 0) - (r.occ_booked ?? 0)),
      tier: (r.occ_series_tier as string) ?? null,
      hidden: !!r.occ_hidden,
    }))
    .sort((a, b2) => (a.startsAt < b2.startsAt ? -1 : 1));

  return {
    firstName: bm.members?.preferred_name || bm.members?.first_name || "this member",
    sourceId: bm.occurrence_id, tz: ctx.timeZone, timeFormat: ctx.timeFormat, classes,
  };
}

export type RebookResult =
  | { ok: true; className: string; when: string }
  | { ok: false; message: string }
  | null;

const REBOOK_REASON: Record<string, string> = {
  plan_not_covering: "Their plan does not cover this class.",
  already_in_class: "They are already in this class.",
  class_full: "That class is full.",
  class_in_past: "That class has already started.",
  class_ended: "That class has already ended.",
  class_not_scheduled: "That class isn’t available.",
  no_such_class: "That class no longer exists.",
  no_such_booking: "That booking no longer exists.",
  different_studio: "That class belongs to a different studio.",
  booking_not_live: "That booking can’t be moved.",
};

/** rebook_member is the boundary (desk-up, re-checks everything). */
export async function rebookMember(_prev: RebookResult, fd: FormData): Promise<RebookResult> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const bookingId = String(fd.get("booking_id") ?? "");
  const targetId = String(fd.get("target_id") ?? "");
  const className = String(fd.get("class_name") ?? "this class");

  const supabase = createClient();
  const { data, error } = await supabase.rpc("rebook_member", { p_booking: bookingId, p_target: targetId });
  if (error) {
    if (error.code === "PT403") return { ok: false, message: "Only owners, managers and front desk can rebook a member." };
    return { ok: false, message: error.message };
  }
  const r = data as unknown as { ok: boolean; reason?: string; class_name?: string; when?: string } | null;
  if (!r?.ok) {
    const msg = r?.reason === "plan_not_covering"
      ? `Their plan does not cover ${className}.`
      : (r?.reason && REBOOK_REASON[r.reason]) || "That couldn’t be done.";
    return { ok: false, message: msg };
  }
  revalidatePath("/schedule");
  revalidatePath("/roster");
  return { ok: true, className: r.class_name ?? className, when: r.when ?? "" };
}

// ===========================================================================
// Decision 92(b) — remove a member from a class. Desk-up. One booking off,
// with or without returning the credit/free class, one email, audit + Journey.
// ===========================================================================
export type RemoveResult =
  | { ok: true; message: string }
  | { ok: false; message: string }
  | null;

const REMOVE_REASON: Record<string, string> = {
  "no such booking": "That booking no longer exists.",
  "This booking is not live.": "That booking is no longer live.",
  "That class has already started.": "That class has already started.",
  "They have already checked in.": "They have already checked in.",
  "only studio staff remove a booking": "Only studio staff can remove a booking.",
};

export async function removeBooking(_prev: RemoveResult, fd: FormData): Promise<RemoveResult> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const bookingId = String(fd.get("booking_id") ?? "");
  const ret = String(fd.get("return") ?? "1") === "1";
  const note = String(fd.get("note") ?? "").trim() || null;

  const supabase = createClient();
  const { data, error } = await supabase.rpc("staff_remove_booking", {
    p_booking_id: bookingId, p_return: ret, p_note: note ?? undefined,
  });
  if (error) {
    return { ok: false, message: REMOVE_REASON[error.message] ?? error.message };
  }
  const r = data as unknown as { ok: boolean; class_name?: string; when?: string } | null;
  revalidatePath("/roster");
  return { ok: true, message: `Booking cancelled: ${r?.class_name ?? "the class"}, ${r?.when ?? ""}.` };
}

// ===========================================================================
// Decision 36(a) — return what a late cancel took. Desk-up. The booking stays
// late_cancelled; the credit or free class goes back, the infraction and any
// desk-pay strike it caused are voided. The reservation fee is never touched.
// ===========================================================================
export async function returnCredit(_prev: RemoveResult, fd: FormData): Promise<RemoveResult> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("return_booking_credit", {
    p_booking_id: String(fd.get("booking_id") ?? ""),
    p_note: (String(fd.get("note") ?? "").trim() || null) as unknown as string,
  });
  if (error) {
    return { ok: false, message: /PT403/.test(error.code ?? "") ? "Only studio staff can return a credit." : error.message };
  }
  const r = data as unknown as { ok: boolean; message?: string } | null;
  revalidatePath("/roster");
  revalidatePath("/members");
  return r?.ok ? { ok: true, message: r.message ?? "Returned." } : { ok: false, message: r?.message ?? "That could not be done." };
}

export type AlwaysRunsState = { ok: boolean; message: string } | null;

/**
 * Decision 21 amendment — "Runs regardless of bookings". Sets the occurrence
 * guarantee_tier to 'always' (on) or null (off); the flex flag and minimum are
 * never touched. Locked once the class is decided (committed or cancelled) or
 * has started — the DB raises PT409, surfaced as "Decided at the cut-off".
 */
export async function setAlwaysRuns(_prev: AlwaysRunsState, fd: FormData): Promise<AlwaysRunsState> {
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const on = String(fd.get("on") ?? "") === "1";
  const supabase = createClient();
  const { error } = await supabase.rpc("set_occurrence_always_runs", {
    p_occurrence_id: occurrenceId, p_on: on,
  });
  if (error) {
    const m = error.message;
    return {
      ok: false,
      message: /PT403/.test(m) ? "Only owners and managers change the timetable."
        : /PT409/.test(m) ? "Decided at the cut-off — this class can no longer be changed."
        : m,
    };
  }
  revalidatePath(`/roster/${occurrenceId}`);
  revalidatePath("/schedule");
  revalidatePath("/schedule/flex");
  return {
    ok: true,
    message: on
      ? "This class runs regardless of bookings now."
      : "Back to flex — it runs only if it reaches its minimum.",
  };
}

export type DayTierState = { ok: boolean; message: string; confirm?: boolean } | null;

/**
 * Decision 21(b) — the day tier switch. A manager makes THIS class core (runs
 * regardless) or flex (runs only if it reaches the minimum) for the day. Flipping
 * back to the class's own tier restores the saved values exactly. The booked
 * members are told when a class becomes flex. Locked once decided or started
 * (PT409), surfaced as "Decided at the cut-off".
 */
export async function setDayTier(_prev: DayTierState, fd: FormData): Promise<DayTierState> {
  const occurrenceId = String(fd.get("occurrence_id") ?? "");
  const tier = String(fd.get("tier") ?? "");
  const confirmCancel = fd.get("confirm_cancel") === "1";
  const supabase = createClient();
  const { data, error } = await supabase.rpc("set_occurrence_day_tier", {
    p_occurrence_id: occurrenceId, p_tier: tier, p_confirm_cancel: confirmCancel,
  });
  if (error) {
    const m = error.message;
    return {
      ok: false,
      message: /PT403/.test(m) ? "Only owners and managers change the timetable."
        : /PT409/.test(m) ? "Decided at the cut-off — this class can no longer be changed."
        : /PT422/.test(m) ? "Choose core or flex."
        : m,
    };
  }
  // Decision 21 (h): after the flex cut-off and under the minimum, the switch
  // cancels the class, so the database asks first.
  const res = data as { ok?: boolean; reason?: string; booked?: number; cancelled?: boolean; restored?: boolean } | null;
  if (res?.ok === false && res.reason === "confirm_cancel") {
    const { data: occ } = await supabase.from("class_occurrences")
      .select("studios(currency)").eq("id", occurrenceId).maybeSingle();
    const ccy = (occ?.studios as { currency?: string } | null)?.currency ?? "PHP";
    return { ok: false, confirm: true, message: flexAfterCutoffLine(res.booked ?? 0, formatMoney(0, ccy)) };
  }
  revalidatePath(`/roster/${occurrenceId}`);
  revalidatePath("/schedule");
  revalidatePath("/schedule/flex");
  if (res?.cancelled) {
    return { ok: true, message: "Switched to flex and cancelled. The coach is paid nothing for it." };
  }
  const restored = res?.restored;
  return {
    ok: true,
    message: restored
      ? "Back to its usual tier for this class."
      : tier === "core"
        ? "Core today — this class runs regardless of bookings."
        : "Flex today — it runs only if it reaches its minimum. Booked members have been told.",
  };
}

// Decision 26(e): the front desk and up release a payment hold at once.
export async function releaseHold(
  bookingId: string,
): Promise<{ ok: boolean; error?: string }> {
  const supabase = createClient();
  const { error } = await supabase.rpc("release_hold", { p_booking_id: bookingId });
  if (error) {
    if (error.code === "PT403") return { ok: false, error: "Only the front desk and up release a hold." };
    if (error.code === "PT409") return { ok: false, error: "That is not a payment hold." };
    return { ok: false, error: "Could not release the hold." };
  }
  revalidatePath("/roster/[occurrenceId]", "page");
  return { ok: true };
}

/**
 * Decision 129 (a): reopen a late class that did not fill, with its walk-in, in
 * one call. Front desk and up; the database re-checks the class and the window.
 */
export async function staffReopenForWalkIn(
  occurrenceId: string, name: string, email: string, mobile: string,
): Promise<{ ok: true; message: string } | { ok: false; message: string }> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const { data, error } = await createClient().rpc("reopen_for_walk_in", {
    p_occurrence: occurrenceId, p_name: name, p_email: email, p_mobile: mobile,
  });
  if (error) return { ok: false, message: error.message };
  const r = data as { ok?: boolean; reason?: string; seat?: string } | null;
  if (!r?.ok) return { ok: false, message: r?.reason ? r.reason.charAt(0).toUpperCase() + r.reason.slice(1) + "." : "Could not reopen it." };
  revalidatePath(`/roster/${occurrenceId}`);
  revalidatePath("/schedule");
  return { ok: true, message: `Reopened with ${name.trim()} added${r.seat === "drop_in" ? " as a drop-in to collect at the desk" : r.seat === "plan" ? " on their plan" : r.seat === "free_first" ? " on a free first class" : ""}.` };
}
