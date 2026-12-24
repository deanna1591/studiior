"use client";

import { useEffect, useState } from "react";
import type { CodePreview } from "@/lib/discount-code";
import { accentSolid } from "@/lib/accent-pair";
import { useFormState, useFormStatus } from "react-dom";
import { buyPlan, type BuyState } from "./actions";
import CodeBox from "@/components/code-box";
import { previewMemberCode } from "@/app/member/code-actions";
import SaveMethodBox from "@/components/member/save-method-box";

function BuyButton({ free = false }: { free?: boolean }) {
  const { pending } = useFormStatus();
  return (
    <button
      disabled={pending}
      style={accentSolid()}
      className="m-tap m-press shrink-0 rounded-full px-4 text-[13px] font-bold disabled:opacity-60"
    >
      {pending ? "Opening…" : free ? "Complete" : "Buy"}
    </button>
  );
}

/** Decision 40: Buy a one-time plan online. On success we get the Xendit hosted
 *  checkout URL and navigate to it (full external navigation). */
export default function BuyPlan({ planId, returnTo, currency = "PHP", saveOption = false, offerCode = null, keepBetter = false, offerNote = null }: {
  planId: string; returnTo?: string | null; currency?: string;
  /** Decision 142: the member's live first class offer, applied without typing. */
  offerCode?: string | null;
  /** Decision 152 (8): the pre-filled code is a Wrapped offer, so a typed code only replaces it at a lower price. */
  keepBetter?: boolean;
  /** Decision 152, build 6c: the line under the applied Wrapped offer. */
  offerNote?: string | null;
  /** Decision 131: offer "Save this method and renew automatically" (recurring plans). */
  saveOption?: boolean;
}) {
  const [state, action] = useFormState<BuyState, FormData>(buyPlan, null);
  // Decision 120(a): a 100% code reads Complete; nothing opens Xendit.
  const [code, setCode] = useState<CodePreview | null>(null);
  useEffect(() => {
    if (state?.ok && state.url) window.location.assign(state.url);
  }, [state]);
  return (
    <form action={action}>
      <input type="hidden" name="plan_id" value={planId} />
      {/* Decision 73b: carry the class to return to after a successful buy. */}
      {returnTo && <input type="hidden" name="return" value={returnTo} />}
      <div className="flex flex-col items-end gap-2">
        <BuyButton free={code?.priceCents === 0} />
        {saveOption && code?.priceCents !== 0 && <div className="w-full max-w-[280px]"><SaveMethodBox /></div>}
        {/* Decision 120: a discount code, checked at once; Buy carries it. */}
        <div className="w-full max-w-[280px] text-right">
          <CodeBox compact currency={currency} onChange={setCode} initialCode={offerCode} keepBetter={keepBetter} offerNote={offerNote}
                   preview={(code) => previewMemberCode({ code, planId })} />
        </div>
      </div>
      {state && !state.ok && state.message && (
        <p className="m-sub mt-1 font-semibold text-ink" role="alert">{state.message}</p>
      )}
    </form>
  );
}
