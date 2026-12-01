"use client";

import { useFormState, useFormStatus } from "react-dom";
import { useEffect } from "react";
import { memberChanged } from "@/lib/member-changed";
import { accentSolid } from "@/lib/accent-pair";
import { bringFriend } from "@/app/member/actions";
import type { BookResult } from "@/app/member/actions";

function Submit() {
  const { pending } = useFormStatus();
  return (
    <button type="submit" disabled={pending}
            className="m-tap m-press w-full rounded-full py-3 text-[14px] font-bold"
            style={accentSolid()}>
      {pending ? "Booking their free class…" : "Book their free class"}
    </button>
  );
}

const field = "m-tap w-full rounded-xl border border-line bg-surface px-3 py-2.5 text-[15px] text-ink";

/**
 * Decision 90 (a): "Add a guest". A friend who is new to the studio gets their
 * own free first class in this class, with the studio's reservation fee due
 * from them online; it comes back to them as credit when they come. A native
 * <details> so it adds no weight until opened. Every refusal is a sentence from
 * book_friend.
 */
export default function GuestInvite({ occurrenceId, canInvite = true }: { occurrenceId: string; canInvite?: boolean }) {
  const [state, action] = useFormState<BookResult, FormData>(bringFriend, null);
  useEffect(() => { if (state?.ok) memberChanged(); }, [state]);

  return (
    <details className="m-card mt-3 overflow-hidden" data-testid="add-guest">
      <summary className="m-press flex cursor-pointer list-none items-center justify-between p-4">
        <span>
          <span className="m-name block text-ink">Add a guest</span>
          <span className="m-subtle text-ink-3">Bring a friend for their free first class.</span>
        </span>
        <span className="m-micro rounded-full px-2 py-0.5"
              style={{ background: "var(--accent-chip)", color: "var(--ink)" }}>Free</span>
      </summary>

      {/* Decision 26(c): the studio only lets members with a plan invite a guest. */}
      {!canInvite ? (
        <div className="border-t border-line p-4">
          <p className="m-sub text-ink">Guest invites are for members with a plan. Pick a plan to bring a friend.</p>
          <a href="/account/plan"
             className="m-tap m-press mt-3 inline-block rounded-full px-5 py-2.5 text-[14px] font-bold"
             style={accentSolid()}>
            See plans
          </a>
        </div>
      ) : (
      <form action={action} className="border-t border-line p-4">
        {state && (
          <p className="m-sub mb-3 rounded-xl px-3 py-2 text-ink" role="status"
             style={{ background: state.ok ? "var(--accent-chip)" : "var(--coral-tint)" }}>
            {state.message}
          </p>
        )}
        {!state?.ok && (
          <>
            <input type="hidden" name="occurrence_id" value={occurrenceId} />
            <div className="flex gap-2">
              <input name="first_name" placeholder="First name" autoComplete="off" required className={`${field} w-1/2`} />
              <input name="last_name" placeholder="Last name" autoComplete="off" className={`${field} w-1/2`} />
            </div>
            <input name="email" type="email" inputMode="email" placeholder="Email" autoComplete="off" required
                   className={`${field} mt-2`} />
            <input name="mobile" type="tel" inputMode="tel" placeholder="Mobile (optional)" autoComplete="off"
                   className={`${field} mt-2`} />
            <p className="m-micro mt-2 text-ink-3">
              Their first class is free. They pay a small reservation fee to hold the spot, and it comes back to
              them as studio credit when they come. You can bring one friend.
            </p>
            <div className="mt-3"><Submit /></div>
          </>
        )}
      </form>
      )}
    </details>
  );
}
