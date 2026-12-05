"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { saveCreatorUpsell, type PlainState } from "./actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

/**
 * Decision 134 (f): the plan the creator page offers after a creator's class
 * ("Loved your class? Our Intro Offer gives you 3 classes in 14 days"). Empty
 * means the Intro Offer. The card hides itself when the plan is not on sale.
 */
export default function CreatorUpsellPanel({ planId, introName, plans }: {
  planId: string | null; introName: string | null; plans: { id: string; name: string }[];
}) {
  const [state, action] = useFormState<PlainState, FormData>(saveCreatorUpsell, null);
  return (
    <form action={action} className="max-w-2xl">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="block text-[13px] text-ink">
          <span className="font-medium">Plan offered on the creator page</span>
          <span className="block text-[12px] leading-[18px] text-ink-3">
            After their creator class, a creator who has not bought anything sees a quiet card with this plan
            and a Buy button. It hides itself when the plan is not on sale or they could not buy it.
          </span>
          <select name="creator_upsell_plan_id" defaultValue={planId ?? ""}
            className="mt-1 w-full rounded border border-line bg-surface px-3 py-2 text-[13px] text-ink">
            <option value="">{introName ? `The Intro Offer (${introName})` : "The Intro Offer (none set, so no card)"}</option>
            {plans.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
          </select>
        </label>
        <div className="mt-3"><Save /></div>
      </div>
    </form>
  );
}
