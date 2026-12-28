"use client";

import { useEffect, useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { accentSolid } from "@/lib/accent-pair";
import { formatMoney } from "@/lib/format-money";
import {
  bestiePriceEach, bestieSaving, bestieSizes, bestieTotal, bestieCheckoutCreditLines, bestieCheckoutButton,
  type BestieOffer,
} from "@/lib/bestie";
import type { BuyState } from "@/lib/xendit-checkout";
import { startBestie, claimBestie, type ClaimState } from "./actions";
import { payBestieDifference, cancelBestieGroup } from "./actions";

export type BestieDay = {
  key: string; label: string;
  items: { id: string; name: string; time: string; instructor: string; free: number }[];
};

function Submit({ label, busy, disabled = false }: { label: string; busy: string; disabled?: boolean }) {
  const { pending } = useFormStatus();
  return (
    <button disabled={pending || disabled} style={accentSolid()}
            className="m-action m-press flex w-full items-center justify-center rounded-xl text-[16px] font-semibold disabled:opacity-60">
      {pending ? busy : label}
    </button>
  );
}

/**
 * Pick a class, pick a group size, pay. The total shown is only a preview:
 * bestie_begin fixes the real amount in the database.
 */
export function BestieForm({ days, offer, currency, creditCents = 0 }: {
  days: BestieDay[]; offer: BestieOffer; currency: string; creditCents?: number;
}) {
  const [state, action] = useFormState<BuyState, FormData>(startBestie, null);
  const [occ, setOcc] = useState<string>("");
  const [size, setSize] = useState<number>(3);
  const chosen = days.flatMap((d) => d.items).find((c) => c.id === occ) ?? null;
  const sizes = chosen ? bestieSizes(chosen.free) : [2, 3, 4, 5, 6];
  const fits = sizes.includes(size);
  const each = bestiePriceEach(size, offer);
  const total = bestieTotal(size, offer);
  const saving = bestieSaving(size, offer);
  // Build 6 (9 (l)): the host's studio credit, shown before paying. The database decides.
  const fmt = (c: number) => formatMoney(c, currency);
  const creditLines = bestieCheckoutCreditLines(creditCents, total, fmt);

  useEffect(() => { if (state?.ok && state.url) window.location.assign(state.url); }, [state]);
  useEffect(() => {
    if (chosen && !sizes.includes(size)) setSize(sizes[sizes.length - 1] ?? 2);
  }, [chosen, sizes, size]);

  return (
    <form action={action} className="space-y-4">
      <input type="hidden" name="occurrence_id" value={occ} />
      <input type="hidden" name="size" value={size} />

      <section>
        <p className="m-micro mb-2 text-ink-3">1. Pick your class</p>
        {days.length === 0 && (
          <div className="m-card p-4">
            <p className="m-sub text-ink-2">No class has room for a group right now. Please check back soon.</p>
          </div>
        )}
        <div className="space-y-3">
          {days.map((d) => (
            <div key={d.key}>
              <p className="m-micro mb-1 text-ink-3">{d.label}</p>
              <ul className="m-card divide-y divide-line overflow-hidden">
                {d.items.map((c) => (
                  <li key={c.id}>
                    <label className="m-press flex cursor-pointer items-center gap-3 px-4 py-3">
                      <input type="radio" name="occ_pick" checked={occ === c.id} onChange={() => setOcc(c.id)} />
                      <span className="min-w-0 flex-1">
                        <span className="block text-[14px] font-medium leading-5 text-ink">
                          <span className="num">{c.time}</span> · {c.name}
                        </span>
                        <span className="m-micro block text-ink-3">
                          {c.instructor ? `with ${c.instructor} · ` : ""}
                          <span className="num">{c.free}</span> {c.free === 1 ? "space" : "spaces"} left
                        </span>
                      </span>
                    </label>
                  </li>
                ))}
              </ul>
            </div>
          ))}
        </div>
      </section>

      <section>
        <p className="m-micro mb-2 text-ink-3">2. How many students, including you?</p>
        <div className="grid grid-cols-5 gap-2">
          {[2, 3, 4, 5, 6].map((n) => {
            const ok = sizes.includes(n);
            return (
              <button key={n} type="button" disabled={!ok} onClick={() => setSize(n)}
                      aria-pressed={size === n}
                      className={`m-press rounded-xl border px-2 py-3 text-[16px] font-semibold disabled:opacity-40 ${
                        size === n ? "border-ink bg-ink text-surface" : "border-line bg-surface text-ink"}`}>
                <span className="num">{n}</span>
              </button>
            );
          })}
        </div>
        {chosen && sizes.length < 5 && (
          <p className="m-micro mt-1 text-ink-3">
            This class has room for a group of up to <span className="num">{sizes[sizes.length - 1] ?? 0}</span>.
          </p>
        )}
      </section>

      {each !== null && total !== null && (
        <section className="m-card p-4">
          <div className="flex items-baseline justify-between gap-3">
            <span className="m-sub text-ink-2"><span className="num">{size}</span> students × <span className="num">{formatMoney(each, currency)}</span></span>
            <span className="num text-[20px] font-semibold text-ink">{formatMoney(total, currency)}</span>
          </div>
          {saving !== null && (
            <p className="m-micro mt-1 text-ink-3">
              Each student saves <span className="num">{formatMoney(saving, currency)}</span> on the regular price.
            </p>
          )}
          {creditLines.length > 0 && (
            <ul className="mt-3 border-t border-line pt-2" data-testid="bestie-credit">
              {creditLines.map((l, i) => (
                <li key={i} className={`flex items-baseline justify-between gap-3 py-1 text-[14px] ${
                  i === creditLines.length - 1 ? "font-semibold text-ink" : "text-ink-2"}`}>
                  <span>{l.label}</span><span className="num">{l.value}</span>
                </li>
              ))}
            </ul>
          )}
          <p className="m-micro mt-2 text-ink-3">
            You pay for the whole group now. Your seats are held while you pay, then you get one link to share
            so each bestie can claim a seat.
          </p>
        </section>
      )}

      {state && !state.ok && state.message && <p className="m-sub text-coral">{state.message}</p>}
      <Submit label={total !== null ? bestieCheckoutButton(creditCents, total, fmt) : "Pay"} busy="Opening checkout…"
              disabled={!occ || !fits || total === null} />
    </form>
  );
}

/** The claim button on the share-link page. */
export function ClaimForm({ token, doneHref }: { token: string; doneHref: string }) {
  const [state, action] = useFormState<ClaimState, FormData>(claimBestie, null);
  useEffect(() => { if (state?.ok) window.location.assign(doneHref); }, [state, doneHref]);
  return (
    <form action={action} className="space-y-2">
      <input type="hidden" name="token" value={token} />
      {state && !state.ok && state.message && <p className="m-sub text-coral">{state.message}</p>}
      <Submit label="Claim my seat" busy="Claiming…" />
    </form>
  );
}

/** Copy the share link, or share it with the phone's own sheet. */
export function ShareLink({ url, text }: { url: string; text: string }) {
  const [copied, setCopied] = useState(false);
  const copy = async () => {
    try {
      if (typeof navigator !== "undefined" && "share" in navigator) {
        await navigator.share({ text, url });
        return;
      }
    } catch { /* closed the sheet: fall through to copy */ }
    try { await navigator.clipboard.writeText(url); setCopied(true); setTimeout(() => setCopied(false), 2500); }
    catch { /* the link is on the screen to copy by hand */ }
  };
  return (
    <div>
      <p className="num break-all rounded-xl border border-line bg-surface px-3 py-2.5 text-[13px] text-ink">{url}</p>
      <button type="button" onClick={copy} style={accentSolid()}
              className="m-action m-press mt-2 flex w-full items-center justify-center rounded-xl text-[16px] font-semibold">
        {copied ? "Link copied" : "Share the link"}
      </button>
    </div>
  );
}

/** Decision 151, build 3: the host pays the difference by a second checkout. */
export function PayDifferenceForm({ groupId, label }: { groupId: string; label: string }) {
  const [state, action] = useFormState<BuyState, FormData>(payBestieDifference, null);
  useEffect(() => { if (state?.ok && state.url) window.location.assign(state.url); }, [state]);
  return (
    <form action={action} className="mt-3 space-y-2" data-testid="bestie-pay-difference">
      <input type="hidden" name="group_id" value={groupId} />
      {state && !state.ok && state.message && <p className="m-sub text-coral">{state.message}</p>}
      <Submit label={label} busy="Opening checkout…" />
    </form>
  );
}

/** The host's cancel, before the cut-off only. Asks once before it acts. */
export function CancelGroupForm({ groupId, amountText }: { groupId: string; amountText: string }) {
  const [state, action] = useFormState<ClaimState, FormData>(cancelBestieGroup, null);
  const [sure, setSure] = useState(false);
  useEffect(() => { if (state?.ok) window.location.reload(); }, [state]);
  if (!sure) {
    return (
      <button type="button" onClick={() => setSure(true)} data-testid="bestie-cancel-open"
              className="m-press m-sub mt-3 text-ink-2 underline underline-offset-4">
        Cancel the group
      </button>
    );
  }
  return (
    <form action={action} className="mt-3 rounded-xl border border-line p-3" data-testid="bestie-cancel">
      <input type="hidden" name="group_id" value={groupId} />
      <p className="m-sub text-ink">
        Cancel the whole group? Every seat goes back to the class, and your {amountText} returns as studio
        credit, not as money. Your besties will be told.
      </p>
      {state && !state.ok && state.message && <p className="m-sub mt-1 text-coral">{state.message}</p>}
      <div className="mt-2 flex items-center gap-4">
        <CancelSubmit />
        <button type="button" onClick={() => setSure(false)} className="m-press m-sub text-ink-2 underline underline-offset-4">
          Keep the group
        </button>
      </div>
    </form>
  );
}
function CancelSubmit() {
  const { pending } = useFormStatus();
  return (
    <button disabled={pending} className="m-press rounded-xl border border-line-2 px-4 py-2 text-[14px] font-semibold text-ink disabled:opacity-60">
      {pending ? "Cancelling…" : "Yes, cancel the group"}
    </button>
  );
}
