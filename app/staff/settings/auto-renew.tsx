"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { saveAutoRenew, type PlainState } from "./actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

/** Decision 131 part 2: the studio switch for automatic renewal. */
export default function AutoRenewPanel({ enabled, saved, onAuto, failing }: {
  enabled: boolean; saved: number; onAuto: number; failing: number;
}) {
  const [state, action] = useFormState<PlainState, FormData>(saveAutoRenew, null);
  return (
    <form action={action} className="max-w-2xl">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5">
          <input type="checkbox" name="auto_renew_enabled" defaultChecked={enabled} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">Renew recurring plans automatically</span> — members save a card or
            Maya once and their plan renews at the end of each period, at the plan&rsquo;s price that day.
            <span className="block text-[12px] leading-[18px] text-ink-3">
              A failed charge is tried again on day 2 and day 5. After the third, booking pauses until it is
              paid; after 30 more days unpaid the plan ends. Nothing is cancelled automatically. GCash stays
              pay-now only.
            </span>
          </span>
        </label>
        {enabled && (
          <p className="mt-3 border-t border-line pt-3 text-[12px] leading-[18px] text-ink-3">
            <span className="num text-ink">{saved}</span> saved {saved === 1 ? "method" : "methods"} ·{" "}
            <span className="num text-ink">{onAuto}</span> on auto-renew ·{" "}
            <span className="num text-ink">{failing}</span> failing.
            {saved === 0 && <> Members are invited once the first method is saved here, so save your own first to check it works.</>}
          </p>
        )}
        <div className="mt-3"><Save /></div>
      </div>
    </form>
  );
}
