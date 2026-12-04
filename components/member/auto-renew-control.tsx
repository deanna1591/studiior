"use client";

import Link from "next/link";
import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { accentSolid } from "@/lib/accent-pair";
import { failingLine, renewsLine, NO_METHOD_LINE, type AutoRenewMembership, type SavedMethod } from "@/lib/auto-renew";
import { retryAutoRenew, setAutoRenew } from "@/app/member/account/profile/method-actions";

/**
 * Decision 131 part 5 and 8: the Auto-renew switch on a recurring plan, with
 * "Renews {date} for {amount}" under it; while charges fail, the reason and a
 * Retry. With no saved method it points to Profile.
 */
export default function AutoRenewControl({ ms, method, amount }: {
  ms: AutoRenewMembership; method: SavedMethod; amount: string;
}) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [on, setOn] = useState(ms.auto_renew && !!method);
  const [message, setMessage] = useState<string | null>(null);

  const toggle = () => start(async () => {
    const next = !on;
    setMessage(null);
    const r = await setAutoRenew(ms.id, next);
    if (r?.ok) { setOn(next); router.refresh(); } else setMessage(r?.message ?? "Could not change it.");
  });
  const retry = () => start(async () => {
    const r = await retryAutoRenew(ms.id);
    setMessage(r?.message ?? null);
    router.refresh();
  });

  const failing = failingLine(ms, method);
  return (
    <div className="mt-3 border-t border-line pt-3" data-testid="auto-renew">
      {method ? (
        <div className="flex items-center justify-between gap-3">
          <div className="min-w-0">
            <p className="text-[15px] font-medium leading-5 text-ink">Auto-renew</p>
            <p className="m-sub text-ink-2">
              {on && !ms.cancelling ? renewsLine(ms.renews_on, amount) : "Off. You renew by hand."}
            </p>
          </div>
          <button type="button" role="switch" aria-checked={on} aria-label="Auto-renew" onClick={toggle}
                  disabled={pending || ms.cancelling}
                  className="relative h-7 w-12 shrink-0 rounded-full transition-colors disabled:opacity-60"
                  style={on ? accentSolid() : { background: "var(--line)" }}>
            <span className="absolute top-0.5 h-6 w-6 rounded-full bg-white shadow transition-all"
                  style={{ left: on ? "calc(100% - 1.625rem)" : "0.125rem" }} />
          </button>
        </div>
      ) : (
        <Link href="/account/profile#payment-method" className="m-sub m-press text-lime-text underline underline-offset-4">
          {NO_METHOD_LINE}
        </Link>
      )}
      {failing && (
        <div className="mt-3 rounded-xl border-l-2 border-coral bg-coral-tint px-3 py-2">
          <p className="m-sub text-ink">{failing}</p>
          <div className="mt-2 flex flex-wrap justify-end gap-2">
            <Link href="/account/profile#payment-method"
                  className="m-tap m-press inline-flex items-center rounded-full border border-line px-4 text-[13px] font-semibold text-ink">
              Update payment method
            </Link>
            {method && (
              <button type="button" onClick={retry} disabled={pending || ms.pending} style={accentSolid()}
                      className="m-tap m-press rounded-full px-4 text-[13px] font-bold disabled:opacity-60">
                {ms.pending ? "Trying…" : pending ? "Retrying…" : "Retry"}
              </button>
            )}
          </div>
        </div>
      )}
      {message && <p className="m-sub mt-2 text-ink" role="status">{message}</p>}
    </div>
  );
}
