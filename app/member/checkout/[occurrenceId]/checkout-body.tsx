"use client";

import { offerCodeFor, isWrappedCode, wrappedOfferNote, type LiveOffer } from "@/lib/offer-code";
import { useEffect, useState, useTransition } from "react";
import SaveMethodBox from "@/components/member/save-method-box";
import { accentSolid } from "@/lib/accent-pair";
import { useFormState, useFormStatus } from "react-dom";
import Link from "next/link";
import { formatMoney } from "@/lib/plans";
import { payeeNoticeLine } from "@/lib/payee-notice";
import { haptic } from "@/lib/haptics";
import GuestInvite from "@/components/member/guest-invite";
import type { FriendInvite } from "@/lib/friend-invite";
import CreditApplied from "@/components/member/credit-applied";
import { PriceAmount, PromoTagChip } from "@/components/price-tag";
import type { PlanPrice } from "@/lib/promo";
import { netTotalCents } from "@/lib/reservation-credit";
import { checkoutPay, payAtDesk, type DeskState } from "./actions";
import CodeBox from "@/components/code-box";
import { previewMemberCode } from "@/app/member/code-actions";
import type { CodePreview } from "@/lib/discount-code";
import type { BuyState } from "@/app/member/account/plan/actions";
import { COACH_TBA } from "@/lib/open-early";

export type CheckoutPlanRow = {
  id: string; type: string; name: string;
  price_cents: number; currency: string; help: string;
  /** Decision 152, build 6c: for the "first month" wording under a Wrapped offer. */
  billing_interval?: string | null;
  // Decision 117: the list price and the promotion in force (null outside a sale).
  list_cents?: number; promo?: PlanPrice | null;
};

/**
 * Decision 88 slice A — the checkout picker. SSR gives it the already-ordered,
 * already-filtered plans and the facts; this owns only the client state the
 * spec asks for: which plan is selected (the summary total follows), and the
 * pay sheet. No full navigation on a radio change — the money call happens only
 * from the sheet's Pay button. The hold + payment are the existing path
 * (checkoutPay → book_class hold + the shared Xendit session).
 */
export default function CheckoutBody({
  occId, className, whenLabel, instructorFirst, coachTba = false, costLine, covered,
  plans, friendInvite, deskPayAvailable, payeeNoticeName, studioName,
  creditCents, creditSource, saveOption = false, providerConnected = true, offer = null,
}: {
  occId: string;
  className: string;
  whenLabel: string;
  instructorFirst: string | null;
  /** Decision 139: no coach yet in a month opened early. */
  coachTba?: boolean;
  costLine: string;
  covered: boolean;
  plans: CheckoutPlanRow[];
  friendInvite: FriendInvite | null;
  deskPayAvailable: boolean;
  payeeNoticeName: string | null;
  studioName: string;
  creditCents: number;
  creditSource?: "gift" | "reservation" | "both";
  /** Decision 131: the studio offers "Save this method and renew automatically". */
  saveOption?: boolean;
  /** Audit wording fixes, 7 Dec (10): an online payment provider is connected. */
  providerConnected?: boolean;
  /** Decision 142: the member's live first class offer, applied without typing. */
  offer?: LiveOffer | null;
}) {
  // Decision 67(b): when online payments settle to an account under a different
  // legal name, say so before the member leaves for Xendit. Blank = no line.
  const payeeLine = payeeNoticeLine(studioName, payeeNoticeName);
  const [selectedId, setSelectedId] = useState(plans[0]?.id ?? "");
  const base = plans.find((p) => p.id === selectedId) ?? plans[0] ?? null;
  // Decision 120: an applied code replaces the price for the selected plan.
  const [code, setCode] = useState<CodePreview | null>(null);
  const selected = base && code?.priceCents != null
    ? { ...base, price_cents: code.priceCents, list_cents: code.listCents ?? base.list_cents, promo: null }
    : base;
  const [sheetOpen, setSheetOpen] = useState(false);

  const [payState, pay] = useFormState<BuyState, FormData>(checkoutPay, null);
  useEffect(() => { if (payState?.ok && payState.url) window.location.assign(payState.url); }, [payState]);

  const [deskState, setDeskState] = useState<DeskState>(null);
  const [deskPending, startDesk] = useTransition();
  function onPayAtDesk() {
    haptic("tap");
    setDeskState(null);
    startDesk(async () => {
      const fd = new FormData();
      fd.set("occurrence_id", occId);
      const res = await payAtDesk(null, fd);
      if (res && "ok" in res) window.location.assign(`/class/${occId}`);
      else setDeskState(res);
    });
  }

  const deskSelected = selected?.type === "drop_in";
  // Decision 106 polish: when credit covers the whole price the total is zero;
  // the primary action completes the purchase (103f: a source-credit payment,
  // no Xendit) and the desk option has nothing to pay for.
  const net = selected ? netTotalCents(creditCents, selected.price_cents) : null;
  const fullyCovered = net === 0;

  return (
    <>
      {/* 1. Selected class */}
      <div className="m-card p-4">
        <h2 className="text-[17px] font-semibold leading-6 text-ink">{className}</h2>
        <p className="m-sub mt-1 text-ink-2">{whenLabel}</p>
        {instructorFirst
          ? <p className="m-sub mt-0.5 text-ink-2">with {instructorFirst}</p>
          : coachTba ? <p className="m-sub mt-0.5 text-ink-2">{COACH_TBA}</p> : null}
        <p className="mt-3 inline-flex rounded-full px-2.5 py-0.5 text-[12px] font-semibold leading-5 text-ink"
           style={{ background: "var(--accent-chip)" }}>{costLine}</p>
        {covered && (
          <p className="m-sub mt-3 text-ink-2">
            Your plan already covers this class.{" "}
            <Link href={`/class/${occId}`} className="text-lime-text underline underline-offset-4">Book it from the class page</Link>.
          </p>
        )}
      </div>

      {plans.length === 0 ? (
        <div className="m-card mt-3 p-4">
          <p className="m-sub text-ink-2">There&rsquo;s nothing to buy online for this class yet. Ask the studio.</p>
        </div>
      ) : (
        <>
          {/* 2. Bring a friend (Decision 90 (b)) */}
          <GuestInvite occurrenceId={occId} invite={friendInvite} />

          {/* 3. Choose how to pay */}
          <section className="mt-5">
            <h2 className="section-label text-ink-2">Choose how to pay</h2>
            <ul className="mt-3 space-y-2.5">
              {plans.map((p) => {
                const on = p.id === selectedId;
                return (
                  <li key={p.id}>
                    <label className="m-card m-press flex cursor-pointer items-center gap-3 p-4"
                           style={on ? { border: "1.5px solid var(--accent-solid)" } : { border: "1.5px solid transparent" }}>
                      <input type="radio" name="checkout_plan" value={p.id} checked={on}
                             onChange={() => { setSelectedId(p.id); setCode(null); haptic("tap"); }}
                             className="sr-only" />
                      <span aria-hidden className="grid h-5 w-5 shrink-0 place-items-center rounded-full border"
                            style={{ borderColor: on ? "var(--accent-solid)" : "var(--line)" }}>
                        {on && <span className="h-2.5 w-2.5 rounded-full" style={{ background: "var(--accent-solid)" }} />}
                      </span>
                      <span className="min-w-0 flex-1">
                        <span className="block text-[15px] font-semibold leading-5 text-ink">{p.name}</span>
                        {p.help && <span className="m-sub mt-0.5 block text-ink-3">{p.help}</span>}
                        {p.promo && <PromoTagChip promo={p.promo} className="mt-1" />}
                      </span>
                      <PriceAmount priceCents={p.price_cents} listCents={p.list_cents} currency={p.currency}
                                   promo={p.promo} className="shrink-0 text-[15px] font-semibold text-ink" />
                    </label>
                  </li>
                );
              })}
            </ul>
            {/* Decision 88 (d): Barkada and private packs are sold under My plan. */}
            <Link href="/account/plan"
                  className="m-sub m-press mt-3 inline-block text-ink-2 underline decoration-line-2 underline-offset-4">
              See all plans
            </Link>
          </section>

          {/* 4. Summary */}
          {selected && (
            <section className="m-card mt-5 p-4">
              <h2 className="section-label text-ink-2">Summary</h2>
              <div className="mt-2 flex items-baseline justify-between gap-3">
                <span className="m-sub text-ink-2">{selected.name}</span>
                <span className="num text-[15px] text-ink">{formatMoney(base?.list_cents ?? base?.price_cents ?? selected.price_cents, selected.currency)}</span>
              </div>
              {!code && base?.promo && base.list_cents != null && base.list_cents > base.price_cents && (
                <div className="mt-1 flex items-baseline justify-between gap-3">
                  <span className="m-sub text-ink-2">{base.promo.promotion_name}</span>
                  <span className="num m-sub text-ink">-{formatMoney(base.list_cents - base.price_cents, selected.currency)}</span>
                </div>
              )}
              <div className="mt-2">
                <CodeBox key={selected.id} name={null} currency={selected.currency}
                         preview={(c) => previewMemberCode({ code: c, planId: selected.id })}
                         onChange={setCode}
                         initialCode={offerCodeFor(offer, selected.id)}
                         keepBetter={isWrappedCode(offer, offerCodeFor(offer, selected.id))}
                         offerNote={wrappedOfferNote(offer, offerCodeFor(offer, selected.id), selected)} />
              </div>
              <CreditApplied creditCents={creditCents} priceCents={selected.price_cents} currency={selected.currency} creditSource={creditSource} />
              <div className="mt-2 flex items-baseline justify-between gap-3 border-t border-line pt-2">
                <span className="text-[15px] font-semibold text-ink">Total</span>
                <span className="num text-[17px] font-semibold text-ink">{formatMoney(netTotalCents(creditCents, selected.price_cents), selected.currency)}</span>
              </div>
            </section>
          )}

          {/* 5. Buttons */}
          <div className="mt-5">
            {!fullyCovered && payeeLine && <p className="m-sub mb-3 text-ink-3">{payeeLine}</p>}
            {fullyCovered ? (
              // Credit covers the whole total: no card, no desk — just finish.
              <form action={pay}>
                <input type="hidden" name="occurrence_id" value={occId} />
                <input type="hidden" name="plan_id" value={selected?.id ?? ""} />
                {code?.code && <input type="hidden" name="code" value={code.code} />}
                <CompleteSubmit />
                {payState && !payState.ok && (
                  <p className="m-sub mt-2 text-center text-coral">
                    {payState.message ?? "That didn’t go through. Please try again."}
                  </p>
                )}
              </form>
            ) : (
              <>
                {/* Audit wording fixes, 7 Dec (10): with no payment provider there is
                    nothing to continue to, so the button is not offered. */}
                {providerConnected && (
                  <button
                    onClick={() => { haptic("tap"); setSheetOpen(true); }}
                    disabled={!selected}
                    style={accentSolid()}
                    className="m-action m-press w-full rounded-xl px-4 text-[16px] font-semibold disabled:opacity-60">
                    Continue to pay
                  </button>
                )}

                {deskSelected && deskPayAvailable ? (
                  <>
                    <button onClick={onPayAtDesk} disabled={deskPending}
                            className="m-press mt-3 w-full rounded-xl px-4 py-3 text-[15px] font-semibold text-ink disabled:opacity-60"
                            style={{ background: "var(--accent-chip)" }}>
                      {deskPending ? "One moment…" : "Pay at the desk"}
                    </button>
                    {deskState && "error" in deskState && (
                      <p className="m-sub mt-2 text-center text-coral">{deskState.error}</p>
                    )}
                  </>
                ) : (
                  // Decision 73c: desk pay off for this member (or a non-drop-in is
                  // selected, which is never a desk payment) — tell them to pay online.
                  !deskPayAvailable && (
                    <p className="m-sub mt-3 text-center text-ink-3" data-testid="checkout-no-pay">
                      {providerConnected
                        ? "Pay online to book. Paying at the desk is not available on this account."
                        : `Paying online is not set up yet. Ask ${studioName} to book you in.`}
                    </p>
                  )
                )}
              </>
            )}
          </div>

          {/* Xendit sheet: amount, the methods the hosted page accepts, and the
              Pay button that holds the seat and opens the hosted checkout. No
              "Save this card" checkbox — the Xendit integration uses one-time
              hosted Payment Sessions and cannot charge a saved card (that is
              Decision 67, not built). */}
          {sheetOpen && selected && (
            <div className="fixed inset-0 z-50 flex items-end justify-center" role="dialog" aria-modal="true">
              <button aria-label="Close" onClick={() => setSheetOpen(false)}
                      className="absolute inset-0 bg-black/40" />
              <div className="relative w-full max-w-lg rounded-t-[22px] bg-surface p-5 pb-8 shadow-xl">
                <div className="mx-auto mb-4 h-1 w-10 rounded-full" style={{ background: "var(--line)" }} />
                <p className="text-center text-[13px] text-ink-2">You&rsquo;ll pay</p>
                <p className="num mt-0.5 text-center text-[30px] font-semibold leading-9 text-ink">
                  {formatMoney(selected.price_cents, selected.currency)}
                </p>
                <p className="m-sub mt-2 text-center text-ink-3">Card or GCash, on the next screen.</p>
                {payeeLine && <p className="m-sub mt-2 text-center text-ink-3">{payeeLine}</p>}

                <form action={pay} className="mt-5">
                  <input type="hidden" name="occurrence_id" value={occId} />
                  <input type="hidden" name="plan_id" value={selected.id} />
                  {code?.code && <input type="hidden" name="code" value={code.code} />}
                  {saveOption && selected.type === "recurring" && <div className="mb-3"><SaveMethodBox /></div>}
                  <PaySubmit amount={formatMoney(selected.price_cents, selected.currency)} />
                </form>
                {payState && !payState.ok && (
                  <p className="m-sub mt-3 text-center text-coral">
                    {/* A hold refusal (full, past cutoff) is specific; anything
                        else is the standard "nothing was charged" line. */}
                    {payState.message
                      ? payState.message
                      : <>Payment did not go through. Nothing was charged. Try again{deskPayAvailable ? " or pay at the desk" : ""}.</>}
                  </p>
                )}
                <button onClick={() => setSheetOpen(false)}
                        className="m-press mt-3 w-full py-2 text-center text-[14px] text-ink-2">
                  Not now
                </button>
              </div>
            </div>
          )}
        </>
      )}
    </>
  );
}

function PaySubmit({ amount }: { amount: string }) {
  const { pending } = useFormStatus();
  return (
    <button disabled={pending} onClick={() => haptic("tap")}
            style={accentSolid()}
            className="m-action m-press w-full rounded-xl px-4 text-[16px] font-semibold disabled:opacity-60">
      {pending ? "Opening…" : `Pay ${amount}`}
    </button>
  );
}

function CompleteSubmit() {
  const { pending } = useFormStatus();
  return (
    <button disabled={pending} onClick={() => haptic("tap")}
            style={accentSolid()}
            className="m-action m-press w-full rounded-xl px-4 text-[16px] font-semibold disabled:opacity-60">
      {pending ? "One moment…" : "Complete"}
    </button>
  );
}
