"use client";

import { useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { formatMoney } from "@/lib/format-money";
import { saveFirstClassOffer, type PlainState } from "./actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

export type FirstClassOfferSettings = {
  enabled: boolean; kind: "percent" | "amount"; pct: number; amount_cents: number | null; hours: number;
  custom_plans: boolean; chosen_plan_ids: string[]; offer_line: string;
  plans: { id: string; name: string; type: string; price_cents: number }[];
};

/**
 * Decision 142: the come back offer after a first class. One switch (off by
 * default), the discount as a percent or a peso amount, how long it lasts and
 * which plans it covers. The emails are edited under Email templates.
 */
export default function FirstClassOfferPanel({ s, currency }: { s: FirstClassOfferSettings; currency: string }) {
  const [state, action] = useFormState<PlainState, FormData>(saveFirstClassOffer, null);
  const [kind, setKind] = useState<"percent" | "amount">(s.kind);
  const [custom, setCustom] = useState(s.custom_plans);
  const chosen = new Set(s.chosen_plan_ids);
  return (
    <form action={action} className="max-w-xl space-y-3">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}
      <label className="flex items-start gap-2 text-[14px] text-ink">
        <input type="checkbox" name="first_class_offer_enabled" defaultChecked={s.enabled} className="mt-1" />
        <span>
          Send a thank you offer after a member&rsquo;s first class
          <span className="mt-0.5 block text-[12px] leading-[18px] text-ink-3">
            About 2 hours after their first class, once per member ever, only to members who said yes to
            marketing and have never bought a plan. One reminder 12 hours before it ends, only if unused.
            Members who get it do not also get the &ldquo;After their first class&rdquo; email.
          </span>
        </span>
      </label>
      <div className="flex flex-wrap items-end gap-3">
        <label className="text-[13px] text-ink">
          <span className="block text-[12px] text-ink-3">Discount</span>
          <select name="first_class_offer_kind" value={kind} onChange={(e) => setKind(e.target.value as "percent" | "amount")}
                  className="mt-1 rounded border border-line bg-surface px-2 py-1.5 text-[14px]">
            <option value="percent">Percent off</option>
            <option value="amount">Amount off</option>
          </select>
        </label>
        {kind === "percent" ? (
          <label className="text-[13px] text-ink">
            <span className="block text-[12px] text-ink-3">Percent</span>
            <input name="first_class_offer_pct" type="number" min={1} max={90} defaultValue={s.pct}
                   className="mt-1 w-20 rounded border border-line bg-surface px-2 py-1.5 text-[14px]" />
          </label>
        ) : (
          <label className="text-[13px] text-ink">
            {/* Typed in whole pesos; the action stores cents. */}
            <span className="block text-[12px] text-ink-3">Amount ({currency})</span>
            <input name="first_class_offer_amount_cents" type="number" min={1} step="1"
                   defaultValue={s.amount_cents != null ? Math.round(s.amount_cents / 100) : ""}
                   className="mt-1 w-28 rounded border border-line bg-surface px-2 py-1.5 text-[14px]" />
          </label>
        )}
        <label className="text-[13px] text-ink">
          <span className="block text-[12px] text-ink-3">Lasts (hours)</span>
          <input name="first_class_offer_hours" type="number" min={1} max={720} defaultValue={s.hours}
                 className="mt-1 w-20 rounded border border-line bg-surface px-2 py-1.5 text-[14px]" />
        </label>
      </div>
      <div>
        <label className="flex items-center gap-2 text-[13px] text-ink">
          <input type="checkbox" name="custom_plans" checked={custom} onChange={(e) => setCustom(e.target.checked)} />
          Choose the plans myself
        </label>
        <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
          Otherwise it covers the intro plan, class packs and memberships. Never a drop-in, a private session or a group package.
        </p>
        {custom && (
          <div className="mt-2 divide-y divide-line rounded border border-line bg-surface px-3">
            {s.plans.map((p) => (
              <label key={p.id} className="flex items-center justify-between gap-3 py-1.5 text-[13px] text-ink">
                <span className="flex items-center gap-2">
                  <input type="checkbox" name="first_class_offer_plan_ids" value={p.id} defaultChecked={chosen.has(p.id)} />
                  {p.name}
                </span>
                <span className="num text-ink-3">{formatMoney(p.price_cents, currency)}</span>
              </label>
            ))}
          </div>
        )}
      </div>
      <p className="text-[12px] leading-[18px] text-ink-3">The email reads: &ldquo;{s.offer_line}&rdquo;. A running sale wins when it is the better price.</p>
      <Save />
    </form>
  );
}
