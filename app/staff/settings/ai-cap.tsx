"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { saveAiCap, type PlainState } from "./actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

/** Decision 150: the most AI may cost this studio in a month. The owner changes
 *  it; a manager reads it. The database holds both rules. */
export default function AiCapPanel({ dollars, used, canEdit }: { dollars: string; used: string | null; canEdit: boolean }) {
  const [state, action] = useFormState<PlainState, FormData>(saveAiCap, null);
  return (
    <form action={action} className="max-w-2xl">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="block text-[13px] leading-[19px] text-ink">
          <span className="font-medium">Monthly AI cap, in US dollars</span>
          <span className="block text-[12px] leading-[18px] text-ink-3">
            From 0 to 100. When it is reached, the AI stops until the next month and the app shows its own
            wording. Your numbers are never affected. 0 turns AI off.
          </span>
          <input name="cap" inputMode="decimal" defaultValue={dollars} disabled={!canEdit}
            className="num mt-2 w-28 rounded border border-line-2 bg-surface px-2.5 py-2 text-[14px] text-ink disabled:opacity-60" />
        </label>
        {used && <p className="mt-2 text-[12px] leading-[18px] text-ink-2">{used}</p>}
        {canEdit ? <div className="mt-3"><Save /></div>
          : <p className="mt-2 text-[12px] text-ink-3">Only the owner can change this.</p>}
      </div>
    </form>
  );
}
