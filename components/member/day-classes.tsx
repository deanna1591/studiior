"use client";
import type { SheetSeed } from "@/lib/sheet-seed";

import { Fragment, useState, useTransition } from "react";
import Link from "next/link";
import { accentSolid } from "@/lib/accent-pair";
import { useRouter } from "next/navigation";
import ClassCard from "./class-card";
import ClassButton from "./class-button";
import { HoldCountdown, PaymentPendingActions } from "./payment-pending";
import { formatMoney } from "@/lib/plans";
import { heldUntilLine, HOLDING_LABEL } from "@/lib/checkout";
import { needsPayOnline, PAY_ONLINE_LABEL } from "@/lib/book-row-route";
import { haptic } from "@/lib/haptics";
import { BOOKING_CLOSED_LABEL } from "@/lib/booking-closed";
import type { BookResult, ActionResult, CheckInResult } from "@/app/member/actions";

/**
 * The day's classes, booked and cancelled OPTIMISTICALLY.
 *
 * The card changes the instant a finger lands — a tap on Book flips the row to
 * booked (the ring, the "Booked", the Cancel action) before the round trip
 * returns, and a buzz confirms it. If the server refuses, the row snaps back
 * and the reason it gave appears above it. That is the whole difference between
 * this feeling like an app and feeling like a form submit that spins.
 *
 * The rules stay on the server. This component receives a fully-resolved
 * descriptor per row — peak-blocked, holding a paid seat, waitlist on or off,
 * the free-cancellation window, whether this is the last peak class of the
 * period — and never recomputes any of it. It only owns the optimistic overlay
 * and the reconciliation, so the peak/flex/publication logic has exactly one
 * home, which is SQL and the page that reads it.
 *
 * The server actions are passed in as props: a server action is a valid prop
 * for a client component, and calling it here rather than through <form action>
 * is what lets the optimistic state lead and the refresh follow.
 */
export type Row = {
  id: string;
  /** For client-side filter pills (1 Nov speed pass): the row carries its own
   *  class-type and instructor ids so the Book tab can filter the already-
   *  fetched week without a server round trip. Presentation only. */
  classTypeId: string | null;
  instructorId: string | null;
  bookingId: string | null;
  /** Raw booking status ('booked' | 'waitlisted' | 'attended' | …), for the
   *  Decision 68 four-state button. */
  bookingStatus: string | null;
  /** Decision 68: checked in (here, at the door, or by a scan). */
  checkedIn: boolean;
  /** Decision 21: a booked flex class still awaiting its cutoff. */
  flexPending: boolean;
  /** The flex cutoff as a short label ("20:00 Sat"), or null for a free-first
   *  PROVISIONAL seat (which has no fixed deadline) — so the two "Waiting for
   *  confirmation" states read differently. */
  pendingLabel: string | null;
  /** Raw ISO instants — the button opens/closes the check-in window on a clock. */
  startsAt: string;
  endsAt: string | null;
  /** Whether the geofenced self check-in can run (the location has coordinates
   *  or does not require them); otherwise the button falls back to the desk code. */
  selfCheckinAvailable: boolean;
  name: string;
  href: string;
  startLabel: string;
  endLabel: string | null;
  durationLabel: string;
  instructor: string | null;
  coachAvatar?: string | null;
  /** Decision 139: the studio's name when the coach is to be announced. */
  coachTba?: string | null;
  room: string | null;
  /** Decision 126: the sheet paints from these the moment the card is tapped. */
  capacity?: number;
  bookedCount?: number;
  waitlistCount?: number | null;
  imageUrl?: string | null;
  imageFocusX?: number | null;
  imageFocusY?: number | null;
  isPeak: boolean;
  /** Decision 22 amendment: a core (or always-runs) class, tinted with an
   *  "Always runs" chip, only when the studio runs guarantees. */
  alwaysRuns: boolean;
  /** Decision 22(f): the flex state chip input, or null (core, or no flex). */
  flexState?: import("@/components/member/flex-chip").FlexChipInput | null;
  /** The resolved state the server computed for this row. */
  base: "none" | "booked" | "waiting" | "holding" | "reservationHold" | "full" | "past" | "peakBlocked" | "future" | "closed";
  /** Decision 103(c): a reservation HOLD (pending_payment comp) expires at this
   *  instant; the row shows "Payment pending" with the minutes left. */
  holdUntil: string | null;
  /** Decision 88 (e): an online checkout hold (state "holding"); Pay now goes
   *  back to the checkout, and the time it ends sits beside it. */
  checkoutHold?: boolean;
  /** Decision 88 (f): Book is a link to /checkout/{occurrence} (not covered,
   *  and no pay at the desk). The free first class row is unaffected. */
  bookToCheckout?: boolean;
  /** The hold's end, already in studio time and the studio's clock format. */
  heldUntilLabel?: string | null;
  /** Decision 103(d) pay-to-keep: an existing free booking owes the fee. The
   *  row shows "Booked, {fee} due by {deadline} to keep your spot" + Pay. */
  dueFee: number | null;
  dueDeadline: string | null;
  spaces: number;
  waitlistPosition: number | null;
  waitlistEnabled: boolean;
  /** §4.2: seats a live waitlist offer is holding — a full class with a
   *  physically free seat, so the status can say WHY it is full. */
  heldSeats: number;
  /** Ask before spending the last peak class of the period. */
  confirmLast: boolean;
  /** For a booked peak class: what cancelling costs, said before they tap it. */
  peakCancelNote: string | null;
  /** Decision 30 / booking window: for a class too far ahead to book yet, the
   *  date it opens for booking — shown instead of a Book button. */
  opensOn: string | null;
  /** Decision 100 (c) (2): inside the booking cut-off, "Booking closed at
   *  {time}" in studio time; null otherwise. */
  closedLine?: string | null;
};

type Override = "booked" | "waiting" | "cancelled" | null;

export default function DayClasses({
  rows,
  bookClass,
  bookFirstFree,
  freeFirstEligible,
  freeEligibleIds,
  selfCheckIn,
  startCheckout,
  payAtDesk,
  cancelBooking,
  currency,
  opensBeforeMin,
  closesAfterMin,
}: {
  rows: Row[];
  bookClass: (p: BookResult, f: FormData) => Promise<BookResult>;
  bookFirstFree: (p: BookResult, f: FormData) => Promise<BookResult>;
  freeFirstEligible: boolean;
  /** Decision 55 follow-up: the occurrences a free booking actually works on
   *  (free_first_class_list, free-bookable). "Book free" shows only on these;
   *  every other row shows the paid Book button + a muted note. */
  freeEligibleIds?: Set<string>;
  selfCheckIn: (bookingId: string, lat: number | null, lng: number | null, accuracy: number | null) => Promise<CheckInResult>;
  startCheckout: (p: ActionResult, f: FormData) => Promise<ActionResult>;
  /** Decision 103 (p): null when the member may not choose to pay at the studio. */
  payAtDesk: ((p: ActionResult, f: FormData) => Promise<ActionResult>) | null;
  /** Decision 103(c): release a reservation hold at once (the existing cancel
   *  path for a pending_payment booking). */
  cancelBooking: (p: ActionResult, f: FormData) => Promise<ActionResult>;
  currency: string;
  opensBeforeMin: number;
  closesAfterMin: number;
}) {
  const router = useRouter();
  // Per-row optimistic overlay and the last error the server returned for it.
  const [override, setOverride] = useState<Record<string, Override>>({});
  const [errors, setErrors] = useState<Record<string, string>>({});
  // Decision 88 (f): rows whose refusal means "pay online" get a checkout link.
  const [payOnline, setPayOnline] = useState<Record<string, boolean>>({});
  const [, startTransition] = useTransition();

  function effectiveState(r: Row): Row["base"] {
    const o = override[r.id];
    if (o === "booked") return "booked";
    if (o === "waiting") return "waiting";
    if (o === "cancelled") return r.base === "waiting" ? "none" : "none";
    return r.base;
  }

  function clearError(id: string) {
    setErrors((e) => (e[id] ? { ...e, [id]: "" } : e));
  }

  function book(r: Row, asWaitlist: boolean) {
    if (r.confirmLast && !asWaitlist && !window.confirm(
      "This is your last peak class for this period. Book it?")) return;
    clearError(r.id);
    // The optimistic flip, in the same frame as the tap.
    setOverride((s) => ({ ...s, [r.id]: asWaitlist ? "waiting" : "booked" }));
    haptic("success");
    startTransition(async () => {
      const fd = new FormData();
      fd.set("occurrence_id", r.id);
      // Decision 30 + 55 follow-up: an eligible member's booking IS the free
      // class ONLY on a row where a free booking works (free_first_class_list,
      // free-bookable). Elsewhere it is the paid Book, so the button and the
      // rule never contradict. (Waitlisting a full class is never the free path.)
      const rowIsFree = freeFirstEligible && !asWaitlist && !!freeEligibleIds?.has(r.id);
      const res = await (rowIsFree ? bookFirstFree(null, fd) : bookClass(null, fd));
      if (res && res.ok === false) {
        // Snap back and say why.
        setOverride((s) => ({ ...s, [r.id]: null }));
        setErrors((e) => ({ ...e, [r.id]: res.message }));
        setPayOnline((p) => ({ ...p, [r.id]: needsPayOnline("reason" in res ? res.reason : null) }));
        haptic("warning");
      } else {
        // Let the server become the source of truth again.
        router.refresh();
        setOverride((s) => ({ ...s, [r.id]: null }));
      }
    });
  }

  return (
    <ul className="space-y-3">
      {rows.map((r) => {
        const state = effectiveState(r);
        const err = errors[r.id];

        // Decision 103(d) pay-to-keep: an existing free booking that owes the
        // fee reads the due text on the row, with Pay.
        const payToKeep = state === "booked" && r.dueFee != null;
        const feeLabel = r.dueFee != null ? formatMoney(r.dueFee, currency) : "";

        const statusLabel =
          state === "reservationHold" ? <HoldCountdown holdUntil={r.holdUntil!} />
          : payToKeep ? <>Booked, {feeLabel} due by {r.dueDeadline} to keep your spot</>
          : state === "booked" ? "Booked"
          : state === "holding" ? HOLDING_LABEL
          : state === "waiting" ? <>You&rsquo;re #<span className="num">{r.waitlistPosition}</span> on the list</>
          : state === "past" ? "This one has started"
          : state === "closed" ? (r.closedLine ?? "Booking closed")
          : state === "full"
            ? (r.heldSeats > 0
                ? <>Full · <span className="num">{r.heldSeats}</span> on hold</>
                : "Fully booked")
          // A peak-blocked row keeps its real seat count as its status — the
          // action carries the reason it cannot be booked.
          : <><span className="num">{r.spaces}</span> left</>;

        const statusTone: "quiet" | "booked" | "full" | "holding" =
          state === "reservationHold" ? "holding"
          : payToKeep ? "booked"
          : state === "booked" ? "booked"
          : state === "holding" ? "holding"
          : state === "full" ? "full"
          : "quiet";

        // Decision 103(c): a multi-word action (Book free, Finish paying, a
        // booked/held/pay-to-keep row) sits on its own full-width line below the
        // text, so the name/coach never truncate. A plain single-word "Book"
        // stays beside.
        const rowIsFreeBtn = state === "none" && freeFirstEligible && !!freeEligibleIds?.has(r.id);
        const stackAction =
          state === "reservationHold" || state === "holding"
          || state === "booked" || state === "waiting"
          || (state === "full" && r.waitlistEnabled)
          || rowIsFreeBtn;
        const btnW = stackAction ? "w-full text-center" : "min-w-[84px]";
        const extraLine = payToKeep && r.pendingLabel
          ? <>We&rsquo;ll confirm by {r.pendingLabel}</> : null;

        let action: React.ReactNode = null;
        // Decision 55 follow-up: set in the Book-button branch when this row is
        // not free-bookable for an eligible member (→ a muted note below).
        let freeNote = false;
        if (state === "past") action = null;
        else if (state === "closed") {
          // Decision 100 (c) (2): the cut-off has passed; the button says so
          // and cannot be tapped. The status line carries the time it closed.
          action = (
            <button type="button" disabled aria-disabled="true"
                    className={`m-tap ${btnW} cursor-default rounded-full px-4 text-[13px] font-bold`}
                    style={{ background: "var(--line)", color: "var(--ink-2)" }}>
              {BOOKING_CLOSED_LABEL}
            </button>
          );
        }
        else if (state === "reservationHold") {
          // Decision 103(c): a reservation hold is "Payment pending", never
          // booked — Finish paying reopens the payment page, Cancel releases it.
          action = (
            <PaymentPendingActions
              occurrenceId={r.id}
              bookingId={r.bookingId}
              cancelBooking={cancelBooking}
              onCancelled={() => setOverride((s) => ({ ...s, [r.id]: "cancelled" }))}
            />
          );
        }
        else if (state === "future") {
          // Too far ahead to book yet — say when it opens, rather than a Book
          // button that would refuse on tap.
          action = (
            <span className="m-meta max-w-[8.5rem] text-right leading-[15px] text-ink-2">
              Opens for booking {r.opensOn}
            </span>
          );
        }
        else if (state === "peakBlocked") {
          action = (
            <span className="m-meta max-w-[7.5rem] text-right leading-[15px] text-ink-2">
              No peak classes left this period
            </span>
          );
        } else if (state === "holding" && r.checkoutHold) {
          // Decision 88 (e): the online checkout's 30-minute hold. Pay now goes
          // back to the checkout; the time it ends sits beside it.
          action = (
            <span className="flex w-full items-center justify-between gap-3">
              <span className="m-meta text-ink-2">{heldUntilLine(r.heldUntilLabel)}</span>
              <Link href={`/checkout/${r.id}`}
                    className="m-tap m-press rounded-full px-4 text-[13px] font-bold"
                    style={accentSolid({ display: "inline-block" })}>
                Pay now
              </Link>
            </span>
          );
        } else if (state === "holding") {
          // Rare (a Stripe studio, mid-payment). Not optimistic — real money is
          // in flight — so these post as ordinary forms.
          action = (
            <span className="flex flex-col items-end gap-1.5">
              <form action={(fd) => { startCheckout(null, fd); }}>
                <input type="hidden" name="kind" value="dropin" />
                <input type="hidden" name="booking_id" value={r.bookingId ?? ""} />
                <button className={`m-tap m-press ${btnW} rounded-full px-4 text-[13px] font-bold`}
                        style={accentSolid()}>
                  Pay now
                </button>
              </form>
              {payAtDesk && (
                <form action={(fd) => { payAtDesk(null, fd); }}>
                  <input type="hidden" name="booking_id" value={r.bookingId ?? ""} />
                  <button className="m-tap m-press text-ink-2 underline decoration-line-2 underline-offset-4 text-[13px]">
                    Pay at the studio
                  </button>
                </form>
              )}
            </span>
          );
        } else if (payToKeep) {
          // Decision 103(d) pay-to-keep: an existing free booking owes the fee.
          // The row carries a Pay button (the due card is still shown too); the
          // flex "we'll confirm by" line sits under the status (extraLine).
          action = (
            <Link href={`/reserve/${r.id}`}
                  className={`m-tap m-press ${btnW} rounded-full px-4 text-[13px] font-bold`}
                  style={accentSolid({ display: "inline-block" })}>
              Pay {feeLabel}
            </Link>
          );
        } else if (state === "booked" || state === "waiting") {
          // Decision 68: one button carries where the member is —
          // Reserved → Check in now → Checked in (or Waiting for a flex class,
          // Waitlisted for a waitlist seat). Tapping Reserved / Waitlisted opens
          // the class page, where Cancel lives.
          action = (
            <ClassButton
              occurrenceId={r.id}
              bookingId={r.bookingId}
              classHref={r.href}
              bookingStatus={state === "booked" ? "booked" : "waitlisted"}
              flexPending={r.flexPending}
              pendingLabel={r.pendingLabel}
              checkedIn={r.checkedIn}
              startsAt={r.startsAt}
              endsAt={r.endsAt}
              opensBeforeMin={opensBeforeMin}
              closesAfterMin={closesAfterMin}
              waitlistPosition={r.waitlistPosition}
              selfCheckinAvailable={r.selfCheckinAvailable}
              bookClass={bookClass}
              bookFirstFree={bookFirstFree}
              selfCheckIn={selfCheckIn}
              onTint={r.alwaysRuns}
            />
          );
        } else if (state === "full") {
          action = r.waitlistEnabled ? (
            <button
              type="button"
              onClick={() => book(r, true)}
              style={r.alwaysRuns
                ? { background: "transparent", color: "var(--ink)", boxShadow: "inset 0 0 0 1.5px var(--ink)" }
                : { background: "var(--accent-chip)", color: "var(--ink)" }}
              className={`m-tap m-press ${btnW} rounded-full px-4 text-[13px] font-bold`}
            >
              Join waitlist
            </button>
          ) : null;
        } else {
          // Decision 30 + 55 follow-up: "Book free" only where a free booking
          // works; a non-eligible row for an eligible member is the paid Book
          // plus a muted note (rendered below the card), so the button and the
          // rule never contradict. Decision 68: Book is the light accent tint.
          const rowIsFree = freeFirstEligible && !!freeEligibleIds?.has(r.id);
          freeNote = freeFirstEligible && !rowIsFree;
          // Decision 88 (f): not covered and no pay at the desk -> Book opens
          // the checkout, exactly as the class page's bookRoute does.
          action = !rowIsFree && r.bookToCheckout ? (
            <Link
              href={`/checkout/${r.id}`}
              style={r.alwaysRuns
                ? { display: "inline-block", background: "transparent", color: "var(--ink)", boxShadow: "inset 0 0 0 1.5px var(--ink)" }
                : { display: "inline-block", background: "var(--accent-chip)", color: "var(--ink)" }}
              className={`m-tap m-press ${btnW} rounded-full px-4 text-center text-[13px] font-bold leading-[44px]`}
            >
              Book
            </Link>
          ) : (
            <button
              type="button"
              onClick={() => book(r, false)}
              style={r.alwaysRuns
                ? { background: "transparent", color: "var(--ink)", boxShadow: "inset 0 0 0 1.5px var(--ink)" }
                : { background: "var(--accent-chip)", color: "var(--ink)" }}
              className={`m-tap m-press ${btnW} rounded-full px-4 text-[13px] font-bold`}
            >
              {rowIsFree ? "Book free" : "Book"}
            </button>
          );
        }

        return (
          // A Fragment, not a wrapping <li>: ClassCard *is* the <li>, so the
          // optional error note is its own sibling <li> rather than an <li>
          // nested in an <li> (which is invalid and a hydration error).
          <Fragment key={r.id}>
            {err && (
              <li className="m-sub border-l-[3px] px-3 py-2 text-ink list-none"
                 role="status"
                 style={{ borderLeftColor: "var(--coral)", background: "var(--coral-tint)" }}>
                {err}
                {payOnline[r.id] && (
                  <>
                    {" "}
                    <Link href={`/checkout/${r.id}`}
                          className="font-bold text-ink underline decoration-line-2 underline-offset-4">
                      {PAY_ONLINE_LABEL}
                    </Link>
                  </>
                )}
              </li>
            )}
            <ClassCard
              href={r.href}
              tag={r.isPeak ? <span className="m-micro mt-0.5 block whitespace-nowrap text-lime-text">Peak</span> : null}
              startLabel={r.startLabel}
              endLabel={r.endLabel}
              durationLabel={r.durationLabel}
              name={r.name}
              instructor={r.instructor}
              coachAvatar={r.coachAvatar}
              coachTba={r.coachTba ?? null}
              room={r.room}
              statusLabel={statusLabel}
              statusTone={statusTone}
              action={action}
              stackAction={stackAction}
              extraLine={extraLine}
              booked={state === "booked"}
              dimmed={state === "past" || state === "peakBlocked"}
              alwaysRuns={r.alwaysRuns}
              flexState={r.flexState ?? null}
              spots={state === "past" ? null : r.spaces}
              seed={seedOf(r)}
            />
            {freeNote && (
              <li className="m-micro list-none px-3 pb-1 pt-0.5 text-ink-3" aria-hidden>
                Free class not available for this one
              </li>
            )}
          </Fragment>
        );
      })}
    </ul>
  );
}

/** Decision 126: a row as the class sheet's first paint. */
function seedOf(r: Row): SheetSeed {
  return {
    id: r.id, name: r.name, starts_at: r.startsAt, ends_at: r.endsAt,
    capacity: r.capacity ?? 0, booked_count: r.bookedCount ?? 0, waitlist_count: r.waitlistCount ?? null,
    room: r.room, instructor: r.instructor, coach_avatar: r.coachAvatar ?? null,
    coach_tba_name: r.coachTba ?? null,
    image_url: r.imageUrl ?? null, image_focus_x: r.imageFocusX ?? null, image_focus_y: r.imageFocusY ?? null,
    always_runs: r.alwaysRuns, flex_state: r.flexState ?? null,
  };
}
