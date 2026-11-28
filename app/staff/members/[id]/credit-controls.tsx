"use client";

import { useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { formatMoney } from "@/lib/format-money";
import {
  addCredit, removeCredit, transferCredit, searchCreditMembers,
  type CreditHit, type CreditState,
} from "./credit-actions";

// Decision 121: Transfer, Add and Remove credit on the Credits card (manager-up).

const field = "w-full rounded-md border border-line bg-surface px-2.5 py-1.5 text-[13px] text-ink";

function Go({ label }: { label: string }) {
  const { pending } = useFormStatus();
  return (
    <button className="rounded-md bg-ink px-3 py-1.5 text-[13px] font-semibold text-surface disabled:opacity-50" disabled={pending}>
      {pending ? "Saving…" : label}
    </button>
  );
}

function Result({ s }: { s: CreditState }) {
  if (!s) return null;
  return s.ok
    ? <p className="text-[12px] leading-4 text-ink-2">{s.message}</p>
    : <p className="rounded border-l-2 border-coral bg-coral-tint px-2 py-1.5 text-[12px] leading-4 text-ink">{s.message}</p>;
}

export default function CreditControls({ memberId, balance, currency }: {
  memberId: string; balance: number; currency: string;
}) {
  const [open, setOpen] = useState<"transfer" | "add" | "remove" | null>(null);
  const [tState, tAction] = useFormState(transferCredit, null);
  const [aState, aAction] = useFormState(addCredit, null);
  const [rState, rAction] = useFormState(removeCredit, null);
  const [term, setTerm] = useState("");
  const [hits, setHits] = useState<CreditHit[]>([]);
  const [to, setTo] = useState<CreditHit | null>(null);
  const max = (balance / 100).toFixed(2);

  async function search(v: string) {
    setTerm(v); setTo(null);
    setHits(v.trim().length >= 2 ? await searchCreditMembers(v, memberId) : []);
  }
  const btn = (k: typeof open, l: string) => (
    <button type="button" onClick={() => setOpen(open === k ? null : k)}
            className="rounded-full border border-line px-2.5 py-1 text-[12px] font-medium text-ink">{l}</button>
  );

  return (
    <div className="mt-3 border-t border-line pt-3">
      <div className="flex flex-wrap gap-1.5">
        {balance > 0 && btn("transfer", "Transfer credit")}
        {btn("add", "Add credit")}
        {balance > 0 && btn("remove", "Remove credit")}
      </div>

      {open === "transfer" && (
        <form action={tAction} className="mt-3 space-y-2">
          <input type="hidden" name="member_id" value={memberId} />
          <input type="hidden" name="to_member_id" value={to?.id ?? ""} />
          <input className={field} value={to ? to.name : term} onChange={(e) => search(e.target.value)}
                 placeholder="Send to (name, email or phone)" autoComplete="off" />
          {!to && hits.length > 0 && (
            <ul className="rounded-md border border-line">
              {hits.map((h) => (
                <li key={h.id}>
                  <button type="button" onClick={() => { setTo(h); setHits([]); }}
                          className="block w-full px-2.5 py-1.5 text-left text-[13px] text-ink hover:bg-paper">
                    {h.name} <span className="text-ink-3">{h.email ?? h.phone ?? ""}</span>
                  </button>
                </li>
              ))}
            </ul>
          )}
          <input className={`${field} font-mono`} name="amount" inputMode="decimal" defaultValue={max}
                 placeholder={`Up to ${formatMoney(balance, currency)}`} />
          <input className={field} name="reason" placeholder="Reason (required)" required />
          <Go label="Transfer credit" />
          <Result s={tState} />
        </form>
      )}

      {open === "add" && (
        <form action={aAction} className="mt-3 space-y-2">
          <input type="hidden" name="member_id" value={memberId} />
          <input className={`${field} font-mono`} name="amount" inputMode="decimal" placeholder="Amount" required />
          <input className={field} name="reason" placeholder="Reason (required, staff only)" required />
          <input className={field} name="note" placeholder="Note to the member (optional)" />
          <Go label="Add credit" />
          <Result s={aState} />
        </form>
      )}

      {open === "remove" && (
        <form action={rAction} className="mt-3 space-y-2">
          <input type="hidden" name="member_id" value={memberId} />
          <input className={`${field} font-mono`} name="amount" inputMode="decimal" defaultValue={max}
                 placeholder={`Up to ${formatMoney(balance, currency)}`} />
          <input className={field} name="reason" placeholder="Reason (required)" required />
          <p className="text-[12px] leading-4 text-ink-3">Removes unused credit only. Nobody is emailed.</p>
          <Go label="Remove credit" />
          <Result s={rState} />
        </form>
      )}
    </div>
  );
}
