"use client";

import { useState, useTransition } from "react";
import { accentSolid } from "@/lib/accent-pair";
import { answerMarketing } from "@/app/member/actions";
import { Note } from "@/components/member/ui";

/**
 * Decision 114 (a) (3): the one news and offers question, for a member who was
 * never asked at sign-up. Home only, after the phone sheet and the waiver card
 * (showMarketingSheet decides). Either answer is recorded and it is never shown
 * again. data-push-hold: the notifications sheet waits for the next open.
 */
export default function MarketingSheet() {
  const [answered, setAnswered] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [pending, start] = useTransition();
  if (answered) return null;

  const answer = (on: boolean) => start(async () => {
    setError(null);
    const r = await answerMarketing(on).catch(() => ({ error: "That did not save. Please try again." }));
    if ("error" in r) setError(r.error);
    else setAnswered(true);
  });

  return (
    <div role="dialog" aria-modal="true" aria-label="Get studio news and offers?"
         data-push-hold data-testid="marketing-ask"
         className="fixed inset-0 z-[60] flex items-end justify-center">
      <div className="absolute inset-0" style={{ background: "rgb(20 16 14 / 0.42)" }} aria-hidden />
      <div className="relative z-10 w-full max-w-lg rounded-t-3xl bg-surface px-5 pb-[max(1.25rem,env(safe-area-inset-bottom))] pt-6 shadow-2xl">
        <h2 className="m-head text-[20px] text-ink">Get studio news and offers?</h2>
        <p className="m-sub mt-1.5 text-ink-2">Class drops, promos and studio updates, about once a week.</p>
        {error && <div className="mt-3"><Note ok={false}>{error}</Note></div>}
        <div className="mt-5 flex gap-2">
          <button type="button" disabled={pending} onClick={() => answer(false)}
                  className="m-action flex-1 rounded-xl border border-line-2 bg-surface text-[16px] font-medium text-ink disabled:opacity-60">
            No thanks
          </button>
          <button type="button" disabled={pending} onClick={() => answer(true)} style={accentSolid()}
                  className="m-action flex-1 rounded-xl text-[16px] font-semibold disabled:opacity-60">
            Yes, please
          </button>
        </div>
      </div>
    </div>
  );
}
