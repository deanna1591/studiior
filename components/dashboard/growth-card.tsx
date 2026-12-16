"use client";

import { useFormState, useFormStatus } from "react-dom";
import { applyGrowthTier, type GrowthState } from "@/app/staff/growth-actions";

/**
 * Decision 106: one class's tier change, used by the class sheet. The dashboard
 * card that stood here became "This week's actions" (Decision 149).
 */

function SubmitPill({ label }: { label: string }) {
  const { pending } = useFormStatus();
  return (
    <button disabled={pending}
      className="rounded border border-line-2 px-2 py-0.5 text-[12px] text-ink-2 hover:text-ink disabled:opacity-50">
      {pending ? "…" : label}
    </button>
  );
}

export function ApplyForm({ occId, tier, scope, label, raise = false }: {
  occId: string; tier: string; scope: "week" | "series"; label: string; raise?: boolean;
}) {
  const [state, action] = useFormState<GrowthState, FormData>(applyGrowthTier, null);
  return (
    <form action={action} className="contents">
      <input type="hidden" name="occurrence_id" value={occId} />
      <input type="hidden" name="tier" value={tier} />
      <input type="hidden" name="scope" value={scope} />
      {raise && <input type="hidden" name="raise_budget" value="1" />}
      <SubmitPill label={label} />
      {state && "error" in state && <span className="text-[11px] text-coral">{state.error}</span>}
    </form>
  );
}
