"use client";

import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import { Icon } from "@/components/member/icons";
import { purchaseStatus, confirmWithXendit } from "@/app/member/purchase/[id]/actions";

const TERMINAL = ["succeeded", "failed", "expired", "cancelled"];

/**
 * Decision 151: the host lands here from the checkout. The same wait as any
 * purchase (the callback is the path, asking Xendit directly is the belt), with
 * Bestie words. On success the page reloads so the server can say whether the
 * group is booked or, rarely, became studio credit.
 */
export default function BestiePoll({ id, initialStatus }: { id: string; initialStatus: string | null }) {
  const [status, setStatus] = useState<string | null>(initialStatus);
  const [timedOut, setTimedOut] = useState(false);
  const started = useRef(Date.now());
  const ticks = useRef(0);

  useEffect(() => {
    if (status && TERMINAL.includes(status)) return;
    let alive = true;
    const tick = async () => {
      if (!alive) return;
      if (Date.now() - started.current > 120_000) { setTimedOut(true); return; }
      const n = ticks.current++;
      const s = n % 2 === 0 ? await confirmWithXendit(id) : await purchaseStatus(id);
      if (!alive) return;
      if (s) setStatus(s);
      if (!s || !TERMINAL.includes(s)) setTimeout(tick, 3000);
    };
    const t = setTimeout(tick, 3000);
    return () => { alive = false; clearTimeout(t); };
  }, [id, status]);

  useEffect(() => {
    if (status === "succeeded" && initialStatus !== "succeeded") window.location.reload();
  }, [status, initialStatus]);

  if (status && ["failed", "expired", "cancelled"].includes(status)) {
    return (
      <div className="m-card p-5 text-center">
        <p className="text-[16px] font-semibold text-ink">Payment didn&rsquo;t go through</p>
        <p className="m-sub mt-1 text-ink-2">Nothing was charged and no seats are held.</p>
        <Link href="/bestie" className="m-press mt-3 inline-block text-lime-text underline underline-offset-4">
          Back to Bestie Pass
        </Link>
      </div>
    );
  }

  if (timedOut) {
    return (
      <div className="m-card p-5 text-center">
        <p className="text-[16px] font-semibold text-ink">Still confirming your payment</p>
        <p className="m-sub mt-1 text-ink-2">
          This is taking longer than usual. If you paid, your group will appear on the Bestie Pass page shortly.
        </p>
        <Link href="/bestie" className="m-press mt-3 inline-block text-lime-text underline underline-offset-4">
          Go to Bestie Pass
        </Link>
      </div>
    );
  }

  return (
    <div className="m-card p-5 text-center">
      <div className="mx-auto mb-2 flex h-11 w-11 items-center justify-center rounded-full"
           style={{ background: "var(--accent-chip)", color: "var(--ink)" }}>
        <Icon name="tick" size={22} />
      </div>
      <p className="text-[16px] font-semibold text-ink">Confirming your payment…</p>
      <p className="m-sub mt-1 text-ink-2">This usually takes a few seconds. Please keep this page open.</p>
    </div>
  );
}
