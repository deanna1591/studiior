"use client";

import { useEffect, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { accentSolid } from "@/lib/accent-pair";
import { methodLabel, REMOVE_CONFIRM, type SavedMethod } from "@/lib/auto-renew";
import { addPaymentMethod, confirmSavedMethod, removePaymentMethod } from "@/app/member/account/profile/method-actions";

/**
 * Decision 131 part 4: the member's saved card or Maya account, brand and last
 * four only. Add / Replace open a Xendit save session (nothing charged); Remove
 * asks once and turns auto-renew off.
 */
export default function PaymentMethod({ method, relink, savedPurchaseId }: {
  method: SavedMethod; relink: boolean; savedPurchaseId: string | null;
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [asking, setAsking] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [checking, setChecking] = useState(!!savedPurchaseId && !method);

  // Back from Xendit: confirm the save at once, then show it.
  useEffect(() => {
    if (!savedPurchaseId) return;
    let live = true;
    (async () => {
      for (let i = 0; i < 6 && live; i++) {
        const st = await confirmSavedMethod(savedPurchaseId);
        if (st && st !== "pending") break;
        await new Promise((r) => setTimeout(r, 2500));
      }
      if (!live) return;
      setChecking(false);
      router.replace("/account/profile#payment-method");
      router.refresh();
    })();
    return () => { live = false; };
  }, [savedPurchaseId, router]);

  const open = () => start(async () => {
    setMessage(null);
    const r = await addPaymentMethod();
    if (r?.ok && r.url) window.location.assign(r.url);
    else setMessage(r?.message ?? "Could not open the payment page.");
  });
  const remove = () => start(async () => {
    const r = await removePaymentMethod();
    setAsking(false);
    if (!r?.ok) setMessage(r?.message ?? "Could not remove it.");
    router.refresh();
  });

  return (
    <section id="payment-method" className="m-card mt-6 scroll-mt-20 p-4">
      <h2 className="m-label text-ink">Payment method</h2>
      {checking ? (
        <p className="m-sub mt-1 text-ink-2">Saving your payment method…</p>
      ) : method ? (
        <>
          <p className="mt-1 text-[15px] font-medium leading-5 text-ink" data-testid="saved-method">{methodLabel(method)}</p>
          <p className="m-sub mt-1 text-ink-2">Your plan renews automatically from this. You can turn auto-renew off on My plan.</p>
          {asking ? (
            <div className="mt-3 rounded-xl border border-line p-3">
              <p className="m-sub text-ink">{REMOVE_CONFIRM}</p>
              <div className="mt-2 flex justify-end gap-2">
                <button type="button" onClick={() => setAsking(false)} disabled={pending}
                        className="m-tap m-press rounded-full border border-line px-4 text-[13px] font-semibold text-ink">Keep it</button>
                <button type="button" onClick={remove} disabled={pending}
                        className="m-tap m-press rounded-full px-4 text-[13px] font-bold text-coral">
                  {pending ? "Removing…" : "Remove"}
                </button>
              </div>
            </div>
          ) : (
            <div className="mt-3 flex justify-end gap-2">
              <button type="button" onClick={() => setAsking(true)} disabled={pending}
                      className="m-tap m-press rounded-full border border-line px-4 text-[13px] font-semibold text-ink-2">Remove</button>
              <button type="button" onClick={open} disabled={pending} style={accentSolid()}
                      className="m-tap m-press rounded-full px-4 text-[13px] font-bold disabled:opacity-60">
                {pending ? "Opening…" : "Replace"}
              </button>
            </div>
          )}
        </>
      ) : (
        <>
          <p className="m-sub mt-1 text-ink-2">
            {relink
              ? "The studio changed how it takes payments. Add your card or Maya again to keep renewing automatically."
              : "Save a card or your Maya account and your plan renews by itself. Nothing is charged now."}
          </p>
          <div className="mt-3 flex justify-end">
            <button type="button" onClick={open} disabled={pending} style={accentSolid()}
                    className="m-tap m-press rounded-full px-4 text-[13px] font-bold disabled:opacity-60">
              {pending ? "Opening…" : "Add a payment method"}
            </button>
          </div>
        </>
      )}
      {message && <p className="m-sub mt-2 font-semibold text-ink" role="alert">{message}</p>}
    </section>
  );
}
