"use client";

import { useEffect } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { sendDemandSignal } from "@/lib/demand-beacon";
import { bookClass, type BookResult } from "./actions";

function Submit({ full }: { full: boolean }) {
  const { pending } = useFormStatus();
  return (
    <button
      className="rounded bg-ink px-3 py-1.5 text-sm font-medium text-white hover:bg-ink-2 disabled:opacity-50"
      disabled={pending}
    >
      {pending ? "…" : full ? "Join waitlist" : "Book"}
    </button>
  );
}

export default function BookButton({ occurrenceId, full }: { occurrenceId: string; full: boolean }) {
  const [result, action] = useFormState<BookResult, FormData>(bookClass, null);
  // Decision 137: after book_class has answered with a refusal, record it.
  useEffect(() => {
    if (result && result.ok === false) sendDemandSignal("refused", occurrenceId, result.reason ?? "refused");
  }, [result, occurrenceId]);

  return (
    <form action={action} className="flex items-center gap-3">
      <input type="hidden" name="occurrence_id" value={occurrenceId} />
      {result && (
        <span className={`text-xs ${result.ok ? "text-lime-text" : "text-ink"}`}>
          {result.message}
        </span>
      )}
      <Submit full={full} />
    </form>
  );
}
