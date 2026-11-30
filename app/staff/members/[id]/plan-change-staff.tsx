"use client";

// Decision 124: the member's own plan change, on the staff profile, with an undo
// for a manager.

import { useState, useTransition } from "react";
import { staffPlanChange } from "./membership-actions";

export default function PlanChangeStaff({ membershipId, line, reason, undo, manager }:
  { membershipId: string; line: string; reason: string | null; undo: "undo_cancel" | "undo_switch" | "unfreeze"; manager: boolean }) {
  const [pending, start] = useTransition();
  const [msg, setMsg] = useState<string | null>(null);
  return (
    <div className="mt-2.5 rounded-lg border-l-[3px] px-2.5 py-2" style={{ borderLeftColor: "var(--ink-2)", background: "var(--paper)" }}
         data-testid="plan-change-staff">
      <p className="text-[13px] leading-[19px] text-ink">{line}</p>
      {reason && <p className="text-[12px] leading-4 text-ink-2">Reason: {reason}</p>}
      {manager && (
        <button type="button" disabled={pending}
                onClick={() => start(async () => { const r = await staffPlanChange(membershipId, undo); setMsg("error" in r ? r.error : r.sentence); })}
                className="mt-1 text-[12px] font-medium leading-4 text-lime-text underline underline-offset-4 disabled:opacity-60">
          {undo === "undo_cancel" ? "Undo for them, keep the plan" : undo === "undo_switch" ? "Undo the switch for them" : "Unfreeze now for them"}
        </button>
      )}
      {msg && <p className="mt-1 text-[12px] leading-4 text-ink-2">{msg}</p>}
    </div>
  );
}
