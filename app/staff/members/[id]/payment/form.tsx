"use client";

import { offerCodeFor, isWrappedCode, offersIn, type LiveOffer } from "@/lib/offer-code";
import { useEffect, useState } from "react";
import { NOT_ON_SALE_TAG } from "@/lib/plan-sale";
import { useFormState, useFormStatus } from "react-dom";
import { Field, Notice, buttonClass, inputClass } from "@/components/ui";
import { INTRO_USED_SENTENCE } from "@/lib/plans";
import { saleAppliedLine, type PlanPrice } from "@/lib/promo";
import { recordPayment, previewStaffCode, type PayState } from "./actions";
import type { CodePreview } from "@/lib/discount-code";
import { amountToCollect, creditToUse } from "@/lib/paid-line";
import { formatMoney } from "@/lib/format-money";

type Plan = {
  id: string; name: string; type: string; price_cents: number; currency: string;
  /** Decision 117: the list price and the promotion in force (price_cents is the sale price). */
  list_cents?: number; promo?: PlanPrice | null;
  /**
   * Decision 24. Null for a plan with no limit and for every plan at a studio
   * with the switch off — so a studio that does not use places sees no line
   * here at all, rather than one reading "unlimited".
   */
  seats: { cap: number; taken: number; remaining: number; is_full: boolean; is_over: boolean } | null;
  /** Decision 24 (a): the plan's cap on the number ever sold is reached. */
  sold_out?: boolean;
  /** Decision 132: outside its sale window. Staff can still sell it; it is tagged. */
  not_on_sale?: boolean;
  /** They already hold this plan, so paying for it is a renewal (Decision 23). */
  holds: boolean;
};
type Booking = { id: string; status: string; label: string };

function Submit() {
  const { pending } = useFormStatus();
  return <button className={buttonClass} disabled={pending}>{pending ? "Recording…" : "Record payment"}</button>;
}

const METHODS = [
  { v: "cash",          l: "Cash" },
  { v: "bank_transfer", l: "Bank transfer" },
  { v: "gcash",         l: "GCash" },
  { v: "card_terminal", l: "Card terminal" },
  { v: "other",         l: "Something else" },
];

export default function PaymentForm({
  memberId, plans, bookings, currency, trialUsed = false, creditBalance = 0, offer = null,
}: {
  memberId: string;
  plans: Plan[];
  bookings: Booking[];
  currency: string;
  /** Decision 62: the member has already had the studio's intro offer. */
  trialUsed?: boolean;
  /** Decision 121: the member's unused credit (reservation, gift, studio). */
  creditBalance?: number;
  /** Decisions 142 and 152 (8): the member's live offer (first class or Wrapped), applied without typing. */
  offer?: LiveOffer | null;
}) {
  const [state, action] = useFormState<PayState, FormData>(recordPayment, null);
  const [kind, setKind] = useState<"plan" | "dropin" | "other">("plan");
  const [planId, setPlanId] = useState(plans[0]?.id ?? "");
  const [amount, setAmount] = useState(
    plans[0] ? (plans[0].price_cents / 100).toFixed(2) : "",
  );
  const [method, setMethod] = useState("cash");
  // Decision 121: use their credit (on by default), editable up to the lesser of
  // the balance and the price. The price is the sale or code price.
  const [useCredit, setUseCredit] = useState(creditBalance > 0);
  const [creditText, setCreditText] = useState<string | null>(null);
  const priceCents = Math.round((Number(String(amount).replace(/,/g, "")) || 0) * 100);
  const creditCents = useCredit && kind !== "other"
    ? creditToUse(creditBalance, priceCents, creditText == null ? null : Math.round((Number(creditText) || 0) * 100))
    : 0;
  const collect = amountToCollect(priceCents, creditCents);
  const chosen = plans.find((p) => p.id === planId);
  // Decision 120: a discount code; Apply checks it and sets the amount.
  const [codeText, setCodeText] = useState("");
  const [codeRes, setCodeRes] = useState<CodePreview | null>(null);
  const [codeBusy, setCodeBusy] = useState(false);
  const codeApplied = codeRes?.ok && codeRes.applied ? codeRes : null;
  async function applyCode() {
    if (!codeText.trim() || !planId) return;
    setCodeBusy(true);
    const r = await previewStaffCode({ memberId, planId, code: codeText });
    setCodeBusy(false);
    setCodeRes(r);
    if (r.ok && r.applied && r.priceCents != null) setAmount((r.priceCents / 100).toFixed(2));
  }

  // Decision 142: a plan the member's first class offer covers gets its code
  // applied at once, the same check Apply runs; staff can still Remove it.
  useEffect(() => {
    // The database names the better code per plan when the member holds two offers.
    const offerCode = kind === "plan" ? offerCodeFor(offer, planId) : null;
    if (!offerCode) return;
    let live = true;
    setCodeText(offerCode);
    previewStaffCode({ memberId, planId, code: offerCode }).then((r) => {
      if (!live) return;
      setCodeRes(r);
      if (r.ok && r.applied && r.priceCents != null) setAmount((r.priceCents / 100).toFixed(2));
    });
    return () => { live = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [planId, kind]);

  // Prefilled from the plan, and editable: a studio that takes 2000 off a 2500
  // plan because somebody paid the rest last month should not have to fight the
  // form about it. What was actually taken is what gets recorded.
  const choosePlan = (id: string) => {
    setPlanId(id);
    setCodeRes(null); setCodeText("");
    const p = plans.find((x) => x.id === id);
    if (p) setAmount((p.price_cents / 100).toFixed(2));
  };

  return (
    <form action={action} className="max-w-md space-y-4">
      {state && !state.ok && <Notice kind="error">{state.message}</Notice>}
      <input type="hidden" name="member_id" value={memberId} />

      <Field label="What is this for">
        <select name="kind" value={kind} className={inputClass}
                onChange={(e) => setKind(e.target.value as typeof kind)}>
          <option value="plan">A membership or pack</option>
          <option value="dropin">A single class</option>
          <option value="other">Something else</option>
        </select>
      </Field>

      {kind === "plan" && (
        <Field label="Which plan">
          <select name="plan_id" value={planId} className={inputClass}
                  onChange={(e) => choosePlan(e.target.value)}>
            {plans.map((p) => (
              <option key={p.id} value={p.id}>
                {p.name} — {p.currency} {(p.price_cents / 100).toFixed(2)}
                {p.promo ? ` (was ${(p.list_cents! / 100).toFixed(2)})` : ""}
                {p.sold_out && !p.holds ? " · Sold out" : ""}
                {p.not_on_sale ? ` · ${NOT_ON_SALE_TAG}` : ""}
              </option>
            ))}
          </select>
          {/* Decision 117: the amount is pre-filled with the sale price; recording
              exactly that amount records the promotion. */}
          {saleAppliedLine(chosen?.promo) && (
            <p className="mt-1.5 text-[12px] leading-[18px] text-ink-2">{saleAppliedLine(chosen?.promo)}</p>
          )}
          {/* Decision 62: an intro offer is bought once per person. The sale is
              refused by activate_purchase (PT409); say so before it is attempted.
              A sentence, so ink on the coral tint with a coral rule. */}
          {chosen?.sold_out && !chosen?.holds ? (
            <p className="mt-1.5 rounded border-l-2 border-coral bg-coral-tint px-2 py-1.5 text-[12px] leading-[18px] text-ink">
              This plan is sold out. Raise its Maximum sold on the plan to sell another.
            </p>
          ) : chosen?.type === "trial" && trialUsed ? (
            <p className="mt-1.5 rounded border-l-2 border-coral bg-coral-tint px-2 py-1.5 text-[12px] leading-[18px] text-ink">
              {INTRO_USED_SENTENCE}
            </p>
          ) : chosen?.holds ? (
            <p className="mt-1.5 text-[12px] leading-[18px] text-ink-3">
              They are already on this plan, so this renews it — the period moves
              on and no new place is taken.
            </p>
          ) : chosen?.seats ? (
            // A refusal is a sentence, so it is ink on the coral tint with a
            // coral rule — never coral type, which measures 4.47 on white.
            <p className={`mt-1.5 text-[12px] leading-[18px] ${
              chosen.seats.is_full
                ? "rounded border-l-2 border-coral bg-coral-tint px-2 py-1.5 text-ink"
                : "text-ink-3"}`}>
              {chosen.seats.is_over ? (
                <>
                  <span className="num">{chosen.seats.taken}</span> members hold this
                  plan and it is limited to <span className="num">{chosen.seats.cap}</span>.
                  It cannot be sold until enough places come free.
                </>
              ) : chosen.seats.is_full ? (
                <>
                  This plan is full — <span className="num">{chosen.seats.cap}</span> of{" "}
                  <span className="num">{chosen.seats.cap}</span> places taken. It
                  cannot be sold until somebody leaves it.
                </>
              ) : (
                <>
                  <span className="num">{chosen.seats.remaining}</span> of{" "}
                  <span className="num">{chosen.seats.cap}</span> places left.
                </>
              )}
            </p>
          ) : null}
        </Field>
      )}

      {kind === "dropin" && (
        <Field label="Which class">
          {bookings.length === 0 ? (
            <p className="text-[13px] leading-5 text-ink-3">
              They are not booked into anything. Book the class first, then record
              the payment against it.
            </p>
          ) : (
            <select name="booking_id" className={inputClass}>
              {bookings.map((b) => (
                <option key={b.id} value={b.id}>
                  {b.label}{b.status === "pending_payment" ? " — awaiting payment" : ""}
                </option>
              ))}
            </select>
          )}
        </Field>
      )}

      {kind === "plan" && (
        <Field label="Discount code (optional)">
          <div className="flex gap-2">
            <input value={codeText} onChange={(e) => { setCodeText(e.target.value); setCodeRes(null); }}
                   className={`${inputClass} font-mono uppercase`} placeholder="Code" autoComplete="off" />
            <button type="button" onClick={applyCode} disabled={codeBusy || !codeText.trim()}
                    className="shrink-0 rounded-md border border-line px-3 text-[13px] font-semibold text-ink disabled:opacity-50">
              {codeBusy ? "Checking…" : "Apply"}
            </button>
          </div>
          {codeApplied && (
            <>
              <input type="hidden" name="code" value={codeApplied.code ?? ""} />
              <p className="mt-1.5 text-[12px] leading-[18px] text-ink-2">
                Code {codeApplied.code}: -{currency} {(codeApplied.discountCents / 100).toFixed(2)}. The amount is the code price.
              </p>
            </>
          )}
          {/* Decision 152 (8): say whose discount this is, so staff do not look for a typed code. */}
          {codeApplied && isWrappedCode(offer, codeApplied.code) && (
            <p className="mt-1.5 text-[12px] leading-[18px] text-ink-2" data-testid="wrapped-offer-applied">
              Their Wrapped offer is applied: {offersIn(offer).find((o) => o.code === codeApplied.code)?.offer_line}.
            </p>
          )}
          {codeRes && !codeApplied && codeRes.message && (
            <p className={`mt-1.5 text-[12px] leading-[18px] ${codeRes.ok ? "text-ink-2"
              : "rounded border-l-2 border-coral bg-coral-tint px-2 py-1.5 text-ink"}`}>{codeRes.message}</p>
          )}
        </Field>
      )}

      <Field label={creditBalance > 0 && kind !== "other" ? `Price (${currency})` : `Amount (${currency})`}>
        <input name="amount" inputMode="decimal" required value={amount}
               onChange={(e) => setAmount(e.target.value)}
               className={`${inputClass} font-mono`} placeholder="0.00" />
      </Field>

      {creditBalance > 0 && kind !== "other" && (
        <Field label="Credit">
          <label className="flex items-center gap-2 text-[13px] leading-5 text-ink">
            <input type="checkbox" checked={useCredit} onChange={(e) => setUseCredit(e.target.checked)} />
            Use their credit: {formatMoney(creditBalance, currency)} available
          </label>
          {useCredit && (
            <input inputMode="decimal" className={`${inputClass} mt-2 font-mono`}
                   value={creditText ?? (creditCents / 100).toFixed(2)}
                   onChange={(e) => setCreditText(e.target.value)}
                   onBlur={() => setCreditText((creditCents / 100).toFixed(2))} />
          )}
          <input type="hidden" name="credit_cents" value={creditCents} />
          <p className="mt-1.5 text-[13px] leading-5 text-ink">
            Amount to collect: <span className="num font-semibold">{formatMoney(collect, currency)}</span>
          </p>
        </Field>
      )}

      {collect === 0 && creditCents > 0 ? (
        <p className="text-[12px] leading-[18px] text-ink-2">Credit covers all of it, so no payment method is recorded.</p>
      ) : (
      <Field label="How they paid">
        <select name="method" value={method} className={inputClass}
                onChange={(e) => setMethod(e.target.value)}>
          {METHODS.map((m) => <option key={m.v} value={m.v}>{m.l}</option>)}
        </select>
      </Field>

      )}

      {method === "other" && (
        <Field label="Say how">
          <input name="method_note" className={inputClass} placeholder="Cheque, voucher, staff perk…" />
        </Field>
      )}

      <Field label="Reference (optional)">
        <input name="reference" className={inputClass} placeholder="Receipt or transfer number" />
        <p className="mt-1 text-[12px] leading-4 text-ink-3">
          Whatever you will look for when you reconcile this. We do not check it.
        </p>
      </Field>

      <Field label="When (optional)">
        <input name="paid_at" type="date" className={inputClass} />
        <p className="mt-1 text-[12px] leading-4 text-ink-3">
          Leave blank for now. Set it if you are catching up on yesterday.
        </p>
      </Field>

      <Submit />
    </form>
  );
}
