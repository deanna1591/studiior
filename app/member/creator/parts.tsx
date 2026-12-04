"use client";

import { useFormState, useFormStatus } from "react-dom";
import { accentSolid } from "@/lib/accent-pair";
import { bookClass, cancelBooking } from "@/app/member/actions";
import { saveFollowers } from "./actions";

function Submit({ children, solid = true }: { children: React.ReactNode; solid?: boolean }) {
  const { pending } = useFormStatus();
  return (
    <button type="submit" disabled={pending}
      className={solid
        ? "m-tap m-press inline-flex items-center justify-center rounded-full px-4 text-[14px] font-bold disabled:opacity-60"
        : "m-sub text-ink-2 underline underline-offset-4 disabled:opacity-60"}
      style={solid ? accentSolid() : undefined}>
      {pending ? "One moment…" : children}
    </button>
  );
}

/** Book a creator session through the ordinary booking action (book_class decides). */
export function BookSession({ occurrenceId }: { occurrenceId: string }) {
  const [res, action] = useFormState(bookClass, null);
  return (
    <form action={action} className="flex flex-col items-end gap-1">
      <input type="hidden" name="occurrence_id" value={occurrenceId} />
      <Submit>Book</Submit>
      {res && <span className={`m-micro max-w-[220px] text-right ${res.ok ? "text-ink-2" : "text-coral"}`}>{res.message}</span>}
    </form>
  );
}

/** Cancel, exactly as any booking (a cancel in time returns the free class). */
export function CancelSession({ bookingId }: { bookingId: string }) {
  const [res, action] = useFormState(cancelBooking, null);
  return (
    <form action={action} className="mt-2"
      onSubmit={(e) => { if (!window.confirm("Cancel this session?")) e.preventDefault(); }}>
      <input type="hidden" name="booking_id" value={bookingId} />
      <Submit solid={false}>Cancel this session</Submit>
      {res && <p className={`m-micro mt-1 ${res.ok ? "text-ink-2" : "text-coral"}`}>{res.message}</p>}
    </form>
  );
}

export function Followers({ applicantId, value }: { applicantId: string; value: number | null }) {
  const [res, action] = useFormState(saveFollowers, null);
  return (
    <form action={action} className="flex items-end gap-2">
      <input type="hidden" name="applicant_id" value={applicantId} />
      <label className="flex-1">
        <span className="m-sub mb-1.5 block font-medium text-ink">Your Instagram followers</span>
        <input name="followers" inputMode="numeric" defaultValue={value ?? ""} placeholder="e.g. 4,200"
               className="m-tap w-full rounded-lg border border-line-2 bg-surface px-3 text-[15px] text-ink" />
      </label>
      <Submit>{value == null ? "Save" : "Confirm"}</Submit>
      {res && <span className={`m-micro ${res.ok ? "text-ink-2" : "text-coral"}`}>{res.message}</span>}
    </form>
  );
}
