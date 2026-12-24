"use client";

import { useEffect, useRef, useState, useTransition } from "react";
import { formatMoney } from "@/lib/format-money";
import type { CodePreview } from "@/lib/discount-code";
import { betterOfTwo } from "@/lib/offer-code";

/**
 * Decision 120: "Have a code?" A link opens a field with Apply; the price line
 * shows "Code {code}: -{amount}" and the refusal sentence sits under the field.
 * The applied code travels in a hidden input named `name` inside the parent
 * form, and onChange tells the parent the new price.
 * Decision 142: initialCode (the member's first class offer) opens the box with
 * the code already in it and applies it once, so nothing is typed.
 * Decision 152 (8): keepBetter (the pre-filled code is a Wrapped offer) means a
 * typed code replaces it only when it gives a lower price; otherwise the offer
 * stays applied and the box says so. Off by default, so every other use of
 * this box behaves exactly as before.
 */
export default function CodeBox({
  preview, currency, name = "code", onChange, compact = false, initialCode = null, keepBetter = false, offerNote = null,
}: {
  preview: (code: string) => Promise<CodePreview>;
  currency: string;
  name?: string | null;
  onChange?: (p: CodePreview | null) => void;
  compact?: boolean;
  initialCode?: string | null;
  keepBetter?: boolean;
  /** Decision 152, build 6c: what the pre-filled Wrapped offer gives on this plan, shown while it is the applied code. */
  offerNote?: string | null;
}) {
  const [open, setOpen] = useState(!!initialCode);
  const [text, setText] = useState(initialCode ?? "");
  const [res, setRes] = useState<CodePreview | null>(null);
  const [pending, start] = useTransition();
  // The offer's own preview, kept so a typed code can be compared with it.
  const offerRes = useRef<CodePreview | null>(null);
  const [kept, setKept] = useState(false);

  function apply() {
    const code = text.trim();
    if (!code) return;
    start(async () => {
      const r = await preview(code);
      const isOffer = !!initialCode && code.toUpperCase() === initialCode.toUpperCase();
      if (isOffer) offerRes.current = r;
      // The better price wins: a typed code that does not beat the offer leaves the offer applied.
      if (keepBetter && !isOffer && initialCode && betterOfTwo(offerRes.current, r) === "offer") {
        setText(initialCode); setRes(offerRes.current); setKept(true);
        onChange?.(offerRes.current);
        return;
      }
      setKept(false);
      setRes(r);
      onChange?.(r.ok && r.applied ? r : null);
    });
  }
  // Apply the pre-filled code once, on first render.
  const applied0 = useRef(false);
  useEffect(() => {
    if (!initialCode || applied0.current) return;
    applied0.current = true;
    apply();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [initialCode]);
  function clear() {
    setRes(null); setText(""); setKept(false); onChange?.(null);
  }

  const applied = res?.ok && res.applied ? res : null;

  if (!open) {
    return (
      <button type="button" onClick={() => setOpen(true)}
              className={`${compact ? "text-[13px]" : "m-sub"} text-ink underline underline-offset-4`}>
        Have a code?
      </button>
    );
  }
  return (
    <div className={compact ? "" : "mt-1"}>
      {applied && name && <input type="hidden" name={name} value={applied.code ?? ""} />}
      <div className="flex gap-2">
        <input value={text} onChange={(e) => { setText(e.target.value); if (res) { setRes(null); onChange?.(null); } }}
               onKeyDown={(e) => { if (e.key === "Enter") { e.preventDefault(); apply(); } }}
               placeholder="Code" autoCapitalize="characters" autoComplete="off" spellCheck={false}
               aria-label="Discount code"
               className="min-w-0 flex-1 rounded-xl border border-line bg-surface px-3 py-2.5 text-[15px] uppercase text-ink" />
        {applied ? (
          <button type="button" onClick={clear}
                  className="m-press shrink-0 rounded-xl px-4 text-[14px] font-semibold text-ink"
                  style={{ background: "var(--accent-chip)" }}>Remove</button>
        ) : (
          <button type="button" onClick={apply} disabled={pending || !text.trim()}
                  className="m-press shrink-0 rounded-xl px-4 text-[14px] font-semibold text-ink disabled:opacity-60"
                  style={{ background: "var(--accent-chip)" }}>{pending ? "Checking…" : "Apply"}</button>
        )}
      </div>
      {applied && (
        <p className="m-sub mt-2 flex items-baseline justify-between gap-3 text-ink">
          <span>Code {applied.code}</span>
          <span className="num">-{formatMoney(applied.discountCents, applied.currency ?? currency)}</span>
        </p>
      )}
      {offerNote && applied && !!initialCode && (applied.code ?? "").toUpperCase() === initialCode.toUpperCase() && (
        <p className="m-sub mt-1 text-ink-2" data-testid="wrapped-offer-note">{offerNote}</p>
      )}
      {kept && applied && (
        <p className="m-sub mt-1 text-ink-2" data-testid="offer-kept">Your Wrapped offer is the better price, so it stays applied.</p>
      )}
      {res && !applied && res.message && (
        <p className={`m-sub mt-2 ${res.ok ? "text-ink-2" : "font-semibold text-ink"}`} role={res.ok ? undefined : "alert"}>{res.message}</p>
      )}
    </div>
  );
}
