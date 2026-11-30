"use client";

import { useState, useTransition } from "react";
import { resendSetup, refundUnclaimed, findMembersToAttach, attachToMember, type AttachCandidate } from "./actions";

/** Decision 118: Resend setup email / Refund on one unclaimed purchase. */
export default function RowActions({ purchaseId, paymentId, held }: {
  purchaseId: string; paymentId: string | null; held: boolean;
}) {
  const [pending, start] = useTransition();
  const [msg, setMsg] = useState<string | null>(null);
  const [confirming, setConfirming] = useState(false);
  const [attaching, setAttaching] = useState(false);
  const [q, setQ] = useState("");
  const [found, setFound] = useState<AttachCandidate[]>([]);
  if (msg) return <span className="text-[12px] leading-4 text-ink-2">{msg}</span>;
  return (
    <div className="flex flex-wrap items-center gap-2">
      {held && (
        <button type="button" disabled={pending}
          onClick={() => start(async () => setMsg((await resendSetup(purchaseId)).message))}
          className="rounded border border-line-2 bg-surface px-2.5 py-1 text-[12px] font-medium text-ink hover:bg-paper disabled:opacity-60">
          Resend setup email
        </button>
      )}
      {/* Decision 118 (b): attach to a member who bought with a different email. */}
      {held && (attaching ? (
        <div className="w-full space-y-1.5" data-testid="attach-member">
          <input value={q} placeholder="Name, email or phone" autoFocus
            onChange={(e) => { const v = e.target.value; setQ(v); findMembersToAttach(v).then(setFound).catch(() => setFound([])); }}
            className="w-full rounded border border-line-2 bg-surface px-2.5 py-1 text-[12px] text-ink" />
          {found.map((m) => (
            <button key={m.id} type="button" disabled={pending}
              onClick={() => start(async () => setMsg((await attachToMember(purchaseId, m.id)).message))}
              className="block w-full rounded border border-line bg-surface px-2.5 py-1 text-left text-[12px] text-ink hover:bg-paper disabled:opacity-60">
              {m.name}{m.email ? ` · ${m.email}` : ""}{m.phone ? ` · ${m.phone}` : ""}
            </button>
          ))}
          <button type="button" onClick={() => setAttaching(false)}
            className="text-[12px] text-ink-3 underline underline-offset-4">Cancel</button>
        </div>
      ) : (
        <button type="button" onClick={() => setAttaching(true)}
          className="rounded border border-line-2 bg-surface px-2.5 py-1 text-[12px] font-medium text-ink hover:bg-paper">
          Attach to member
        </button>
      ))}
      {paymentId && (confirming ? (
        <>
          <span className="text-[12px] text-ink-2">Refund in full?</span>
          <button type="button" disabled={pending}
            onClick={() => start(async () => setMsg((await refundUnclaimed(paymentId)).message))}
            className="rounded bg-ink px-2.5 py-1 text-[12px] font-medium text-paper disabled:opacity-60">
            Refund
          </button>
          <button type="button" onClick={() => setConfirming(false)}
            className="text-[12px] text-ink-3 underline underline-offset-4">Keep</button>
        </>
      ) : (
        <button type="button" onClick={() => setConfirming(true)}
          className="rounded border border-line-2 bg-surface px-2.5 py-1 text-[12px] font-medium text-ink hover:bg-paper">
          Refund
        </button>
      ))}
    </div>
  );
}
