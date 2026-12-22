import type { FriendInvite } from "@/lib/friend-invite";
import { seatKindOf } from "@/lib/cancel-notice";
import type { SeatKind } from "@/lib/cancel-notice";
import { showsAlwaysRuns } from "@/lib/tier-tint";
import { bookingClosedLabelFor } from "@/lib/booking-closed-label";
import { formatMoney } from "@/lib/format-money";
import { memberFeeCents } from "@/lib/reservation-route";
import type { FlexChipInput } from "@/components/member/flex-chip";
import type {
  DetailOccurrence, DetailType, DetailBooking,
} from "@/components/member/class-detail-body";

/**
 * Decision 126: the class sheet's data, from ONE call (member_class_sheet).
 *
 * The full page, the intercepting sheet and the client sheet all turn the same
 * payload into the same ClassDetailBody props here, so none of them can drift.
 * The payload carries, in the same shapes, the rows the 15 reads of the old
 * loader returned (test/class_sheet_parity_test.sql compares them), plus the
 * member's bootstrap row for the studio settings the sheet reads.
 */
export type FreeFirst = { eligible: boolean; isFreeBooking: boolean };
/** Decision 21 amendment: a flex class not yet decided — when it will be
 *  confirmed, and how the deadline is expressed. Null for core/always/decided. */
export type Pending = { until: string | null; mode: string } | null;

export type ClassSheetPayload = {
  occ: Record<string, unknown> & { is_private?: boolean | null };
  type: unknown;
  booking: Record<string, unknown> | null;
  active_guests: number;
  /** Decision 90 (b). Absent in a sheet cached before it shipped. */
  friend_invite?: FriendInvite | null;
  elig: { ok?: boolean } | null;
  free_count: number;
  pend: { deadline_at: string | null; mode: string }[] | null;
  checkin: { checked_in_at: string } | null;
  paid_count: number;
  group: unknown;
  cover: boolean | null;
  held_dup: { hold_until: string | null } | null;
  pend_rows: { occurrence_id: string; booking_id: string | null; status: string; hold_until: string | null }[] | null;
  due_rows: { occurrence_id: string; fee_cents: number }[] | null;
  flex_rows: { paid_count: number; min_bookings: number | null; reached_minimum: boolean; committed: boolean; book_by?: string | null }[] | null;
  waiver: { exists?: boolean; require_waiver?: boolean; signed?: boolean } | null;
  boot: Record<string, unknown> | null;
  member_id: string;
};

export type ClassSheetProps = {
  occ: DetailOccurrence; type: DetailType; booking: DetailBooking;
  timeZone: string; timeFormat: "24h" | "12h"; waitlistEnabled: boolean;
  friendInvite: FriendInvite | null; alwaysRuns: boolean;
  flexState: FlexChipInput | null; freeFirst: FreeFirst; pending: Pending;
  checkedIn: boolean; checkedInAt: string | null; selfCheckinAvailable: boolean;
  opensBeforeMin: number; closesAfterMin: number;
  unpaid: boolean; covered: boolean; seatKind: SeatKind;
  group: { isHost: boolean; host: string; plan: string; groupId: string } | null;
  /** Decision 151: a Bestie Pass seat (a group seat with no Barkada group behind it). */
  bestie: boolean;
  waiverBlocked: boolean; cutoffMinutes: number; bookingClosedLabel: string | null;
  duplicateHold: boolean; holdTime: string | null; deskPayAvailable: boolean;
  reservationHold: { bookingId: string | null; holdUntil: string } | null;
  checkoutHold: { bookingId: string | null; holdUntil: string } | null;
  due: { feeCents: number } | null;
  reservationFeeLabel: string | null; creditCoversFee: boolean;
};

type Boot = {
  studio_timezone?: string; time_format?: string; waitlist_enabled?: boolean;
  guarantees_enabled?: boolean;
  checkin_opens_minutes_before?: number; checkin_closes_minutes_after?: number;
  cancellation_cutoff_minutes?: number; booking_cutoff_minutes?: number;
  desk_pay_available?: boolean; free_first_reservation_fee_cents?: number; fee_waived?: boolean;
  currency?: string; reservation_credit_cents?: number;
};

/** Null when there is nothing to show; { privateId } for a private session,
 *  whose own page carries its own cancel and move (Decision 116). */
export function classSheetProps(p: ClassSheetPayload | null):
  ClassSheetProps | { privateId: string } | null {
  if (!p || !p.occ) return null;
  const occ = p.occ;
  const id = occ.id as string;
  if (occ.is_private) return { privateId: id };
  const b = (p.boot ?? {}) as Boot;
  const timeZone = b.studio_timezone ?? "UTC";
  const timeFormat: "24h" | "12h" = b.time_format === "12h" ? "12h" : "24h";
  const feeCents = memberFeeCents({ reservationFeeCents: b.free_first_reservation_fee_cents ?? 0, feeWaived: b.fee_waived ?? false });

  const pendRows = p.pend_rows ?? [];
  const holdRow = pendRows.find((r) => r.occurrence_id === id && r.status === "pending_payment") ?? null;
  const ckRow = pendRows.find((r) => r.occurrence_id === id && r.status === "checkout_hold") ?? null;
  const dueRow = (p.due_rows ?? []).find((r) => r.occurrence_id === id) ?? null;
  const gr = p.group as { is_host: boolean; group_purchases: {
    id: string; members: { first_name: string | null } | null;
    membership_plans: { name: string } | null } | null } | null;
  const group = gr?.group_purchases
    ? { isHost: gr.is_host, host: gr.group_purchases.members?.first_name ?? "the host",
        plan: gr.group_purchases.membership_plans?.name ?? "Group", groupId: gr.group_purchases.id }
    : null;
  const pend = (p.pend ?? [])[0];
  const bk = (p.booking ?? null) as DetailBooking;
  const bps = (p.booking as { payment_source?: string | null } | null)?.payment_source ?? null;
  const freeCount = p.free_count ?? 0;
  // Decision 36 amendment: which cancel wording this seat gets.
  const seatKind = seatKindOf({
    paymentSource: bps,
    creditEntryId: (p.booking as { credit_entry_id?: string | null } | null)?.credit_entry_id ?? null,
    isFreeBooking: freeCount > 0,
  });
  // Decision 73b: a booked drop-in seat with no succeeded payment is unpaid.
  const unpaid = bk?.status === "booked" && bps === "drop_in" && (p.paid_count ?? 0) === 0;
  const loc = (occ as { locations?: { latitude: number | null; longitude: number | null;
    self_checkin_requires_location: boolean } | null }).locations ?? null;
  const w = p.waiver;
  const flexRows = p.flex_rows ?? [];
  return {
    occ: occ as unknown as DetailOccurrence,
    type: (p.type ?? null) as DetailType,
    booking: bk,
    timeZone, timeFormat,
    waitlistEnabled: b.waitlist_enabled ?? true,
    friendInvite: p.friend_invite ?? null,
    alwaysRuns: showsAlwaysRuns(b.guarantees_enabled ?? false, {
      tier: (occ as { guarantee_tier?: string | null }).guarantee_tier ?? null,
      flex: (occ as { flex?: boolean | null }).flex ?? null,
      seriesTier: (occ as { class_series?: { guarantee_tier?: string | null } | null }).class_series?.guarantee_tier ?? null,
      seriesFlex: (occ as { class_series?: { flex?: boolean | null } | null }).class_series?.flex ?? null,
    }),
    flexState: flexRows[0] ? {
      tier: "flex", paid: flexRows[0].paid_count, min: flexRows[0].min_bookings,
      reached: flexRows[0].reached_minimum, committed: flexRows[0].committed,
      bookBy: flexRows[0].book_by ?? null } : null,
    freeFirst: { eligible: p.elig?.ok === true, isFreeBooking: freeCount > 0 },
    checkedIn: p.checkin != null || bk?.status === "attended",
    checkedInAt: p.checkin?.checked_in_at ?? null,
    selfCheckinAvailable: loc
      ? (loc.self_checkin_requires_location === false || (loc.latitude != null && loc.longitude != null))
      : false,
    opensBeforeMin: b.checkin_opens_minutes_before ?? 60,
    closesAfterMin: b.checkin_closes_minutes_after ?? 30,
    // Decision 21 amendment / Decision 30 amendment: pending with or without a time.
    pending: pend?.deadline_at
      ? { until: pend.deadline_at, mode: pend.mode }
      : ((bk as { provisional?: boolean } | null)?.provisional ? { until: null, mode: "free" } : null),
    unpaid,
    seatKind,
    covered: p.cover === true,
    group,
    // Decision 151, 4 (h): a Bestie seat shows no Cancel button.
    bestie: bps === "group" && !group && bk?.status === "booked",
    // Decision 35 amendment: waiver at the door.
    waiverBlocked: !!(w?.require_waiver && w.exists && !w.signed),
    cutoffMinutes: b.cancellation_cutoff_minutes ?? 720,
    bookingClosedLabel: bookingClosedLabelFor(occ.starts_at as string, b.booking_cutoff_minutes ?? 0, timeZone, timeFormat),
    duplicateHold: p.held_dup != null,
    holdTime: p.held_dup?.hold_until ?? null,
    deskPayAvailable: b.desk_pay_available ?? true,
    reservationHold: holdRow && holdRow.hold_until ? { bookingId: holdRow.booking_id, holdUntil: holdRow.hold_until } : null,
    checkoutHold: ckRow && ckRow.hold_until ? { bookingId: ckRow.booking_id, holdUntil: ckRow.hold_until } : null,
    due: dueRow ? { feeCents: dueRow.fee_cents } : null,
    reservationFeeLabel: feeCents > 0 ? formatMoney(feeCents, b.currency ?? "") : null,
    creditCoversFee: feeCents > 0 && (b.reservation_credit_cents ?? 0) >= feeCents,
  };
}
