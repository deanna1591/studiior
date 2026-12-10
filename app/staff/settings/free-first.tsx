"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { saveFreeFirst, type PlainState } from "./actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

/**
 * Decision 30's switch — the door. Off by default: a studio that never turns it
 * on shows no "first class free" anywhere, in the member app or here. On, anyone
 * who signs up on their own books their first class for nothing — no host, no
 * invite, no card. It shares Bring a friend's once-ever rule: one free class per
 * person in total, whichever door they came through. Turning it back off never
 * charges anyone already booked — their seat is an ordinary comp booking.
 */
export default function FreeFirstPanel({
  enabled, peakAllowed, coreOnly, seatsPerClass, confirmAt, reservationFeeCents, reservationFrom, currency, waivedCount = 0,
}: { enabled: boolean; peakAllowed: boolean; coreOnly: boolean;
     seatsPerClass: number | null; confirmAt: number | null;
     reservationFeeCents: number; reservationFrom: string | null; currency: string; waivedCount?: number }) {
  const [state, action] = useFormState<PlainState, FormData>(saveFreeFirst, null);

  return (
    <form action={action} className="max-w-2xl">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}

      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5">
          <input type="checkbox" name="free_first_class_enabled" defaultChecked={enabled} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">A new member&rsquo;s first class is free</span> — anyone
            signs up on their own and their first class costs nothing. No card needed.
            <span className="block text-[12px] leading-[18px] text-ink-3">
              One free class per person, ever, shared with Bring a friend, so someone brought as a
              friend cannot also get a free sign-up class. They sign the waiver in the app before the
              class, and become an ordinary member afterwards.
            </span>
          </span>
        </label>

        <label className="mt-3 flex items-start gap-2.5 border-t border-line pt-3">
          <input type="checkbox" name="free_first_peak_allowed" defaultChecked={peakAllowed} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Allow free first classes at peak times</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">
              A free seat is one a paying member cannot have, and the instructor is paid regardless.
              Turn this off to keep free classes out of your busiest hours; they can still book those
              paying. (Only matters if you use peak hours.)
            </span>
          </span>
        </label>

        <label className="mt-3 flex items-start gap-2.5 border-t border-line pt-3">
          <input type="checkbox" name="free_first_core_only" defaultChecked={coreOnly} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Free seats on core classes only</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">
              Keep free first classes off your flex slots, so a free seat is never the one booking
              that makes a flex class run.
            </span>
          </span>
        </label>

        <div className="mt-3 border-t border-line pt-3">
          <label className="block text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Most free seats in one class</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">
              A cap so a single class does not fill with free seats. Leave blank for no cap.
            </span>
            <input type="number" name="free_first_seats_per_class" min={1} step={1}
                   defaultValue={seatsPerClass ?? ""} placeholder="No cap"
                   className="mt-1.5 w-28 rounded border border-line-2 bg-paper px-2 py-1 text-[13px] text-ink num" />
          </label>
        </div>

        <div className="mt-3 border-t border-line pt-3">
          <label className="block text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Confirm a free seat once the class has</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">
              A free booking waits &ldquo;to be confirmed&rdquo; until the class holds at least this
              many people in total (paid or free); it confirms the moment it does. If the class never
              reaches it by the cutoff, the person keeps their free class and is offered another.
              Leave blank to confirm free seats the moment they book. (Needs your guarantees or flex
              cutoff — it rides the same deadline.)
            </span>
            <span className="mt-1.5 flex items-center gap-1.5">
              <input type="number" name="free_first_confirm_at" min={2} step={1}
                     defaultValue={confirmAt ?? ""} placeholder="On booking"
                     className="w-28 rounded border border-line-2 bg-paper px-2 py-1 text-[13px] text-ink num" />
              <span className="text-[12px] text-ink-3">people</span>
            </span>
          </label>
        </div>

        <div className="mt-3 border-t border-line pt-3">
          <label className="block text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Reservation fee</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">
              Charged only when a first-timer books their free class. Comes off their next purchase
              when they show up. Kept if they don&rsquo;t. Leave at 0 for no fee.
            </span>
            <span className="mt-1.5 flex items-center gap-1.5">
              <span className="text-[13px] text-ink-3">{currency}</span>
              <input type="number" name="free_first_reservation_fee" min={0} step="0.01"
                     defaultValue={reservationFeeCents > 0 ? (reservationFeeCents / 100).toString() : ""}
                     placeholder="0"
                     className="w-28 rounded border border-line-2 bg-paper px-2 py-1 text-[13px] text-ink num" />
            </span>
          </label>
          {reservationFeeCents > 0 && waivedCount > 0 && (
            <p className="mt-2 text-[12px] leading-[18px] text-ink-3">
              <a href="/members?plan=fee_waived" className="underline">Members with the fee waived: {waivedCount}</a>
            </p>
          )}
        </div>

        <div className="mt-3 border-t border-line pt-3">
          <label className="block text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Reservation fee applies to classes from</span>
            <span className="block text-[12px] leading-[18px] text-ink-3">
              Leave blank for new bookings only. Set a date and free bookings already made for
              classes on or after it are asked to pay the fee or be released.
            </span>
            <input type="date" name="free_first_reservation_from"
                   defaultValue={reservationFrom ?? ""}
                   className="mt-1.5 rounded border border-line-2 bg-paper px-2 py-1 text-[13px] text-ink" />
          </label>
        </div>

        <div className="mt-3"><Save /></div>
      </div>
    </form>
  );
}
