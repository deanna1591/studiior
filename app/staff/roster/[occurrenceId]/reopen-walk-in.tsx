"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { staffReopenForWalkIn } from "../actions";

/**
 * Decision 129 (a): on a late class that did not fill, before it starts, front
 * desk and up can put it back on with the walk-in in it. One confirmation.
 */
export default function ReopenWalkIn({ occurrenceId, time }: { occurrenceId: string; time: string }) {
  const router = useRouter();
  const [busy, start] = useTransition();
  const [name, setName] = useState("");
  const [email, setEmail] = useState("");
  const [mobile, setMobile] = useState("");
  const [confirming, setConfirming] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; message: string } | null>(null);

  function submit() {
    setMsg(null);
    if (!confirming) { setConfirming(true); return; }
    start(async () => {
      const r = await staffReopenForWalkIn(occurrenceId, name, email, mobile);
      setConfirming(false);
      setMsg(r);
      if (r.ok) router.refresh();
    });
  }
  const field = "w-full rounded border border-line bg-surface px-2.5 py-1.5 text-[14px] text-ink";
  return (
    <div data-testid="reopen-walk-in" className="mb-5 max-w-md rounded border border-line bg-surface px-3.5 py-3">
      <p className="text-[13px] font-medium text-ink">Reopen for walk-in</p>
      <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
        This class did not fill. If somebody walked in, put it back on with them in it.
      </p>
      <div className="mt-2 space-y-2">
        <input className={field} placeholder="Name" value={name} onChange={(e) => setName(e.target.value)} />
        <input className={field} placeholder="Email" type="email" value={email} onChange={(e) => setEmail(e.target.value)} />
        <input className={field} placeholder="Mobile (optional)" value={mobile} onChange={(e) => setMobile(e.target.value)} />
      </div>
      {confirming && !busy && (
        <p className="mt-2 text-[13px] leading-5 text-ink" role="alert">
          Reopen {time} for a walk-in? It runs as confirmed, and pay is counted at the start.{" "}
          <button type="button" onClick={() => setConfirming(false)} className="text-ink-2 underline underline-offset-4">Cancel</button>
        </p>
      )}
      <button type="button" disabled={busy || !name || !email} onClick={submit}
              className="mt-2 rounded-full px-3.5 py-1.5 text-[13px] font-medium disabled:opacity-60"
              style={{ background: "var(--accent-solid)", color: "var(--accent-on-solid)" }}>
        {busy ? "Reopening…" : confirming ? "Yes, reopen it" : "Reopen for walk-in"}
      </button>
      {msg && <p className="mt-2 text-[13px] leading-5" style={{ color: msg.ok ? "var(--lime-text)" : "var(--ink)" }} role="status">{msg.message}</p>}
    </div>
  );
}
