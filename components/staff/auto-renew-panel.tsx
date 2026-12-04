"use client";

import { useState, useTransition } from "react";
import { lastChargeLine, methodLabel, shortDate, type SavedMethod, type StaffAutoRenewMembership } from "@/lib/auto-renew";
import { formatMoney } from "@/lib/plans";
import { staffRetryAutoRenew, staffTurnOffAutoRenew } from "@/app/staff/members/[id]/auto-renew-actions";

/**
 * Decision 131 part 11: the saved method (brand and last four only), auto-renew
 * on or off, the next charge and the last result, with Retry now and Turn off.
 * Staff never add or see a token.
 */
export default function AutoRenewPanel({ ms, method, timeZone }: {
  ms: StaffAutoRenewMembership; method: SavedMethod; timeZone: string;
}) {
  const [pending, start] = useTransition();
  const [msg, setMsg] = useState<string | null>(null);
  const tzDate = (iso: string) => new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone }).format(new Date(iso));
  const fmt = (c: number | null | undefined, cur?: string) => (c == null ? "" : formatMoney(c, cur ?? ms.currency));
  const on = ms.auto_renew && !!method;
  const failing = ms.attempts > 0 || ms.blocked;
  return (
    <div className="mt-2 rounded-lg border border-line px-2.5 py-2 text-[12px] leading-[18px]" data-testid="staff-auto-renew">
      <p className="text-ink">
        Auto-renew <span className="font-semibold">{on ? "on" : "off"}</span>
        {" · "}{method ? methodLabel(method) : "no saved method"}
      </p>
      {on && ms.next_charge_on && !ms.blocked && (
        <p className="text-ink-2">
          Next charge {shortDate(ms.next_charge_on)}{ms.amount_cents != null && <> · <span className="num">{fmt(ms.amount_cents)}</span></>}
          {ms.pending && <> · charging now</>}
        </p>
      )}
      <p className={failing ? "text-coral" : "text-ink-3"}>{lastChargeLine(ms, tzDate, fmt)}</p>
      <div className="mt-1.5 flex flex-wrap gap-3">
        {on && (failing || ms.status === "past_due") && (
          <button type="button" disabled={pending || ms.pending}
                  onClick={() => start(async () => setMsg((await staffRetryAutoRenew(ms.id)).message))}
                  className="font-medium text-lime-text underline underline-offset-4 disabled:opacity-60">
            Retry now
          </button>
        )}
        {ms.auto_renew && (
          <button type="button" disabled={pending}
                  onClick={() => start(async () => setMsg((await staffTurnOffAutoRenew(ms.id)).message))}
                  className="font-medium text-ink-2 underline underline-offset-4 disabled:opacity-60">
            Turn off auto-renew
          </button>
        )}
      </div>
      {msg && <p className="mt-1 text-ink" role="status">{msg}</p>}
    </div>
  );
}
