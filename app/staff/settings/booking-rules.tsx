"use client";

import { useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { saveBookingRules, type PlainState } from "./actions";
import { cutoffParts, cutoffLabel } from "@/lib/booking-rules";
import { DESK_PAY_MODES, normaliseDeskPayMode, type DeskPayMode } from "@/lib/desk-pay-mode";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

/**
 * Settings → Booking rules (manager-up). The three fields /welcome sets, now
 * reachable after onboarding, plus the late-cancel-consumes-credit switch. The
 * cancellation cut-off is entered as hours + minutes and stored as total
 * minutes (cancellation_cutoff_minutes); the live label reads 720 as "12 h".
 */
export default function BookingRulesPanel({
  windowDays, cutoffMinutes, requireWaiver, lateCancelConsumesCredit,
  checkinOpensBefore, checkinClosesAfter,
  bookingCutoffMinutes, maxFutureBookings, maxUnpaidBookings, waitlistEnabled,
  deskPayMode = "earned",
  finaliseAttendance, finaliseDaysAfter,
  lateFlexCutoffMinutes = 60,
}: {
  windowDays: number;
  cutoffMinutes: number;
  requireWaiver: boolean;
  lateCancelConsumesCredit: boolean;
  checkinOpensBefore: number;
  checkinClosesAfter: number;
  bookingCutoffMinutes: number;
  maxFutureBookings: number | null;
  maxUnpaidBookings: number | null;
  waitlistEnabled: boolean;
  deskPayMode?: DeskPayMode;
  finaliseAttendance: boolean;
  finaliseDaysAfter: number;
  lateFlexCutoffMinutes?: number;
}) {
  const [state, action] = useFormState<PlainState, FormData>(saveBookingRules, null);
  const parts = cutoffParts(cutoffMinutes);
  const [hours, setHours] = useState(parts.hours);
  const [minutes, setMinutes] = useState(parts.minutes);
  const label = cutoffLabel(hours * 60 + minutes);

  const num =
    "w-20 rounded border border-line bg-surface px-2.5 py-1.5 text-[14px] text-ink num";

  return (
    <form action={action} className="max-w-2xl space-y-3">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}

      {/* Booking window */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="block text-[13px] font-medium text-ink" htmlFor="booking_window_days">
          How far ahead members can book
        </label>
        <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
          A membership plan&rsquo;s own window overrides this.
        </p>
        <div className="mt-2 flex items-center gap-2">
          <input id="booking_window_days" name="booking_window_days" type="number" min={0} step={1}
                 defaultValue={windowDays} className={num} />
          <span className="text-[13px] text-ink-2">days</span>
        </div>
      </div>

      {/* Booking closes — booking_cutoff_minutes */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="block text-[13px] font-medium text-ink" htmlFor="booking_cutoff_minutes">
          Booking closes
        </label>
        <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
          After this point members can&rsquo;t book or join the waitlist for that class, and the
          Book button reads &ldquo;Booking closed&rdquo;. 0 lets members book until the class
          starts. Staff can always add someone from the roster.
        </p>
        <div className="mt-2 flex items-center gap-2">
          <input id="booking_cutoff_minutes" name="booking_cutoff_minutes" type="number"
                 min={0} max={1440} step={1} defaultValue={bookingCutoffMinutes} className={num} />
          <span className="text-[13px] text-ink-2">minutes before the class starts</span>
        </div>
      </div>

      {/* Decision 129: late flex cut-off — late_flex_cutoff_minutes (0 = off) */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="block text-[13px] font-medium text-ink" htmlFor="late_flex_cutoff_minutes">
          Late flex cut-off (minutes)
        </label>
        <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
          Flex classes right after a running class by the same coach stay bookable until this
          many minutes before they start. 0 turns this off.
        </p>
        <div className="mt-2 flex items-center gap-2">
          <input id="late_flex_cutoff_minutes" name="late_flex_cutoff_minutes" type="number"
                 min={0} max={720} step={1} defaultValue={lateFlexCutoffMinutes} className={num} />
          <span className="text-[13px] text-ink-2">minutes before the class starts</span>
        </div>
      </div>

      {/* Maximum future bookings per member — max_future_bookings (blank = no limit) */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="block text-[13px] font-medium text-ink" htmlFor="max_future_bookings">
          Maximum future bookings per member
        </label>
        <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
          Counts bookings for classes that haven&rsquo;t started yet. Leave blank for no limit.
        </p>
        <div className="mt-2 flex items-center gap-2">
          <input id="max_future_bookings" name="max_future_bookings" type="number"
                 min={1} max={100} step={1} defaultValue={maxFutureBookings ?? ""}
                 placeholder="No limit" className={num} />
          <span className="text-[13px] text-ink-2">bookings (blank = no limit)</span>
        </div>
      </div>

      {/* Unpaid bookings allowed — max_unpaid_bookings (blank = no limit) */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="block text-[13px] font-medium text-ink" htmlFor="max_unpaid_bookings">
          Unpaid bookings allowed
        </label>
        <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
          When set, members can&rsquo;t hold more than this many unpaid bookings in the app — a new
          one asks them to pay first (they can still pay at the desk). Staff bookings from the
          roster are never capped. Leave blank for no limit; 0 means pay before every booking.
        </p>
        <div className="mt-2 flex items-center gap-2">
          <input id="max_unpaid_bookings" name="max_unpaid_bookings" type="number"
                 min={0} max={100} step={1} defaultValue={maxUnpaidBookings ?? ""}
                 placeholder="No limit" className={num} />
          <span className="text-[13px] text-ink-2">unpaid bookings (blank = no limit)</span>
        </div>
      </div>

      {/* Cancellation cut-off — hours + minutes, stored as total minutes */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <p className="text-[13px] font-medium text-ink">Cancellation cut-off</p>
        <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
          How long before a class a member must cancel to avoid a late cancellation.
        </p>
        <div className="mt-2 flex items-center gap-2">
          <input name="cutoff_hours" type="number" min={0} step={1} value={hours}
                 onChange={(e) => setHours(Math.max(0, Math.floor(Number(e.target.value) || 0)))}
                 className={num} aria-label="Cut-off hours" />
          <span className="text-[13px] text-ink-2">h</span>
          <input name="cutoff_minutes" type="number" min={0} max={59} step={1} value={minutes}
                 onChange={(e) => setMinutes(Math.max(0, Math.floor(Number(e.target.value) || 0)))}
                 className={num} aria-label="Cut-off minutes" />
          <span className="text-[13px] text-ink-2">m</span>
          <span className="ml-1 text-[12px] text-ink-3">= {label}</span>
        </div>
      </div>

      {/* Check-in window — when the "Check in now" button opens and closes */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <p className="text-[13px] font-medium text-ink">Check-in window</p>
        <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
          When a member&rsquo;s class shows the &ldquo;Check in now&rdquo; button — from this
          many minutes before it starts until this many minutes after.
        </p>
        <div className="mt-2 flex flex-wrap items-center gap-2">
          <input name="checkin_opens_minutes_before" type="number" min={0} step={1}
                 defaultValue={checkinOpensBefore} className={num} aria-label="Opens minutes before" />
          <span className="text-[13px] text-ink-2">min before</span>
          <span className="mx-1 text-ink-3">·</span>
          <input name="checkin_closes_minutes_after" type="number" min={0} step={1}
                 defaultValue={checkinClosesAfter} className={num} aria-label="Closes minutes after" />
          <span className="text-[13px] text-ink-2">min after</span>
        </div>
      </div>

      {/* Waitlist — waitlist_enabled */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5">
          <input type="checkbox" name="waitlist_enabled" defaultChecked={waitlistEnabled} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Waitlist</span> — when a class is full, members can
            join a waitlist and are offered a place if one frees up. Turn this off and a full
            class simply says it&rsquo;s full.
          </span>
        </label>
      </div>

      {/* Pay at the desk — desk_pay_mode (Decision 73 (c)) */}
      <div className="rounded border border-line bg-surface px-3.5 py-3" id="desk-pay">
        <p className="text-[13px] font-medium text-ink">Pay at the desk</p>
        {DESK_PAY_MODES.map((m) => (
          <label key={m.value} className="mt-2 flex items-start gap-2.5">
            <input type="radio" name="desk_pay_mode" value={m.value}
                   defaultChecked={normaliseDeskPayMode(deskPayMode) === m.value} className="mt-1" />
            <span className="text-[13px] leading-[19px] text-ink">
              <span className="font-medium">{m.label}</span>
              <span className="mt-0.5 block text-[12px] text-ink-3">{m.help}</span>
            </span>
          </label>
        ))}
      </div>

      {/* Waiver */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5">
          <input type="checkbox" name="require_waiver" defaultChecked={requireWaiver} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Require a signed waiver</span> — a member must
            sign the studio&rsquo;s waiver before their first booking.
          </span>
        </label>
      </div>

      {/* Late cancel consumes credit + the no-show read-only line */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5">
          <input type="checkbox" name="late_cancel_consumes_credit"
                 defaultChecked={lateCancelConsumesCredit} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">A late cancellation uses up the credit</span> —
            a member who cancels after the cut-off is charged the class, same as if
            they had come. Turn this off and a late cancellation returns the credit.
          </span>
        </label>
        <p className="mt-3 border-t border-line pt-3 text-[12px] leading-[18px] text-ink-3">
          A no-show uses up the credit. Someone booked in who never arrives is
          charged the class — there is nothing to turn off.
        </p>
      </div>

      {/* Decision 75a: finalise attendance — mark unmarked bookings no-show. */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5">
          <input type="checkbox" name="finalise_attendance" defaultChecked={finaliseAttendance} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Mark unmarked bookings as no-show</span> — a
            member booked in who was never checked in is recorded as a no-show once
            the class is finalised. The instructor and the desk can still mark
            attendance until then.
          </span>
        </label>
        <div className="mt-3 flex items-center gap-2 border-t border-line pt-3">
          <label className="text-[13px] leading-[19px] text-ink" htmlFor="finalise_days_after">Finalise</label>
          <input id="finalise_days_after" name="finalise_days_after" type="number" min={0} max={7}
                 defaultValue={finaliseDaysAfter}
                 className="num w-16 rounded border border-line bg-paper px-2 py-1 text-[13px] text-ink" />
          <span className="text-[13px] leading-[19px] text-ink-3">day(s) after the class, at midnight (0 = the same night).</span>
        </div>
      </div>

      <div><Save /></div>
    </form>
  );
}
