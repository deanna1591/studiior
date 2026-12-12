"use client";

import { setFreeFirstOverride } from "@/app/staff/roster/actions";
import { usePopupSwitch } from "@/components/schedule/use-popup-switch";
import { freeFirstOptimistic, freeFirstOutcome } from "@/lib/popup-switch";

export type FreeFirstCardState = {
  override: "open" | "closed" | null;
  effectiveOpen: boolean;
  rulesOpen: boolean;
  reason: string | null;   // 'core_only' | 'series' | 'disabled' | null
};

function noteFor(s: FreeFirstCardState): string {
  // An override that merely REPEATS the studio rules — say so (and the marker
  // shows nothing). The Follow-studio-rules link still clears it.
  if (s.override === "open" && s.rulesOpen) return "Open by studio rules (override not needed)";
  if (s.override === "closed" && !s.rulesOpen) return "Closed by studio rules (override not needed)";
  if (s.override === "open") return "Opened for this class";
  if (s.override === "closed") return "Closed for this class";
  if (s.effectiveOpen) return "Open by studio rules";
  if (s.reason === "core_only") return "Closed by studio rules (flex class)";
  if (s.reason === "series") return "Closed by studio rules (this recurring class is off)";
  return "Closed by studio rules";
}

/**
 * Decision 30 amendment (b) follow-up — "Open to first-timers" for this one
 * class, in the Schedule calendar's class popup (moved from the roster page).
 * The checkbox shows the TRUE state (by rules or override). Ticking a
 * rules-closed class writes 'open'; unticking a rules-open class writes 'closed';
 * the link clears it back to the studio rules. Front desk and up; the DB is the
 * boundary.
 *
 * Decision 126 (c): the tick shows at once and onChange tells the calendar at
 * the same moment, so the block's "Trials" marker follows; a refusal puts both
 * back and shows the sentence. The popup stays open across a change.
 */
export default function FreeFirstCard({ occurrenceId, initial, onChange }: {
  occurrenceId: string;
  initial: FreeFirstCardState;
  onChange?: (s: FreeFirstCardState) => void;
}) {
  const sw = usePopupSwitch<FreeFirstCardState>(initial);
  const s = sw.shown;

  // Tick → open; untick → closed; the link → null (follow the studio rules).
  // (A rules-open class unticked becomes an explicit 'closed'; a rules-closed
  // class ticked becomes an explicit 'open'.)
  const send = (value: "open" | "closed" | null) => {
    if (sw.pending) return;
    const before = sw.saved;
    const fd = new FormData();
    fd.set("occurrence_id", occurrenceId);
    fd.set("value", value ?? "");
    sw.run(freeFirstOptimistic(before, value),
      async () => freeFirstOutcome(await setFreeFirstOverride(null, fd), before),
      { optimistic: (v) => onChange?.(v), rollback: (v) => onChange?.(v), settled: (v) => onChange?.(v) });
  };

  return (
    <div className="mt-3 border-t border-line pt-3">
      <p className="text-[13px] font-semibold text-ink">Free first classes</p>
      <div className="mt-2">
        <label className="flex items-center gap-2.5">
          <input type="checkbox" checked={s.effectiveOpen}
                 onChange={() => send(s.effectiveOpen ? "closed" : "open")}
                 className="h-4 w-4" />
          <span className="text-[13px] text-ink">Open to first-timers</span>
        </label>
      </div>
      <p className="mt-1.5 text-[12px] text-ink-2">{noteFor(s)}</p>
      {s.override !== null && (
        <div className="mt-1">
          <button type="button" onClick={() => send(null)}
                  className="text-[12px] text-lime-text underline underline-offset-2">Follow studio rules</button>
        </div>
      )}
      {sw.error && sw.message && <p className="mt-1 text-[12px]" style={{ color: "var(--coral-deep)" }}>{sw.message}</p>}
    </div>
  );
}
