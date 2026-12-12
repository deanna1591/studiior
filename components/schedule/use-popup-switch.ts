"use client";

import { useCallback, useRef, useState } from "react";
import { switchBegin, switchDismiss, switchInit, switchSettle, type SwitchOutcome, type SwitchState } from "@/lib/popup-switch";

/**
 * Decision 126 (c): a popup switch that ticks at once. `run` shows the new
 * value immediately, sends the change, and keeps it or rolls it back on the
 * answer (lib/popup-switch.mjs holds the rule). A second change while one is in
 * flight is ignored. `optimistic` and `rollback` let the caller mirror the same
 * value somewhere else (the class block behind the popup) and undo it.
 */
export function usePopupSwitch<T>(initial: T) {
  const [state, setState] = useState<SwitchState<T>>(() => switchInit(initial));
  const ref = useRef(state);
  const put = (s: SwitchState<T>) => { ref.current = s; setState(s); };

  const run = useCallback((next: T, send: () => Promise<SwitchOutcome<T>>,
                           hooks?: { optimistic?: (v: T) => void; rollback?: (v: T) => void; settled?: (v: T) => void }) => {
    if (ref.current.pending) return;
    const before = ref.current.saved;
    put(switchBegin(ref.current, next));
    hooks?.optimistic?.(next);
    void (async () => {
      let outcome: SwitchOutcome<T>;
      try { outcome = await send(); } catch { outcome = { kind: "refused" }; }
      const after = switchSettle(ref.current, outcome);
      put(after);
      if (outcome.kind === "ok") hooks?.settled?.(after.saved);
      else hooks?.rollback?.(before);
    })();
  }, []);

  const dismiss = useCallback(() => put(switchDismiss(ref.current)), []);
  return { ...state, run, dismiss };
}
