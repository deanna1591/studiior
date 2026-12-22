"use client";

import { useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { BESTIE_COLLECT_METHODS } from "@/lib/bestie";
import { bestieDoorCheck, bestieMarkCollected, type BestieDeskState } from "../bestie-actions";

const quiet =
  "inline-flex items-center rounded border border-line-2 bg-surface px-2.5 py-1 text-[12px] leading-[16px] text-ink hover:bg-paper disabled:opacity-45";

function Go({ label, busy, name, value }: { label: string; busy: string; name?: string; value?: string }) {
  const { pending } = useFormStatus();
  return <button className={quiet} disabled={pending} name={name} value={value}>{pending ? busy : label}</button>;
}

/**
 * Decision 151, build 3: the two buttons under a Bestie seat that still reads
 * "Check ID at desk". One tap each; the database does the rest.
 */
export function BestieDoorButtons({ bookingId, occurrenceId, rejected }: {
  bookingId: string; occurrenceId: string; rejected: boolean;
}) {
  const [state, action] = useFormState<BestieDeskState, FormData>(bestieDoorCheck, null);
  return (
    <form action={action} className="mt-1.5 flex flex-wrap items-center gap-2" data-testid="bestie-door">
      <input type="hidden" name="booking_id" value={bookingId} />
      <input type="hidden" name="occurrence_id" value={occurrenceId} />
      <Go label="ID checked" busy="Saving…" name="answer" value="ok" />
      {!rejected && <Go label="Not a student" busy="Saving…" name="answer" value="rejected" />}
      {state && !state.ok && <span className="text-[12px] leading-4 text-coral">{state.message}</span>}
    </form>
  );
}

/** "Owes ₱X" on the host, with "Mark collected". No seat is ever cancelled for it. */
export function BestieOwes({ groupId, occurrenceId, label }: { groupId: string; occurrenceId: string; label: string }) {
  const [state, action] = useFormState<BestieDeskState, FormData>(bestieMarkCollected, null);
  const [open, setOpen] = useState(false);
  return (
    <div className="mt-1.5" data-testid="bestie-owes">
      <div className="flex flex-wrap items-center gap-2">
        <span className="rounded-full px-2 py-0.5 text-[11px] font-semibold"
              style={{ background: "var(--coral-tint)", color: "var(--coral)" }}>{label}</span>
        {!open && (
          <button type="button" className={quiet} onClick={() => setOpen(true)}>Mark collected</button>
        )}
      </div>
      {open && (
        <form action={action} className="mt-1.5 flex flex-wrap items-center gap-2">
          <input type="hidden" name="group_id" value={groupId} />
          <input type="hidden" name="occurrence_id" value={occurrenceId} />
          <label className="text-[12px] leading-4 text-ink-2">
            Paid by{" "}
            <select name="method" defaultValue="cash"
                    className="rounded border border-line-2 bg-surface px-1.5 py-1 text-[12px] text-ink">
              {BESTIE_COLLECT_METHODS.map((m) => <option key={m.value} value={m.value}>{m.label}</option>)}
            </select>
          </label>
          <Go label="Confirm collected" busy="Saving…" />
          <button type="button" className="text-[12px] leading-4 text-ink-3 underline underline-offset-4" onClick={() => setOpen(false)}>
            Not yet
          </button>
        </form>
      )}
      {state && !state.ok && <p className="mt-1 text-[12px] leading-4 text-coral">{state.message}</p>}
    </div>
  );
}
