"use client";

// Decision 124: change, cancel or freeze a recurring membership, as the mockup
// screens 2 to 5 (the sheet) and the controls on My plan (3c, 6).

import { useEffect, useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { accentSolid } from "@/lib/accent-pair";
import { planChange } from "@/app/member/account/plan/change-actions";
import {
  REASON_CHIPS, chargeNote, freezeProblem, cancelledLine, switchLine, foundingLine,
  shortDay, periodWord, daysBetween, addDaysIso,
} from "@/lib/plan-change";

export type PlanChangeOptions = {
  membership_id: string;
  plan_id: string;
  plan_name: string;
  renews_on: string;
  period: string;
  today: string;
  rescue_offer: "freeze" | "free_class" | "none";
  sold_cap: number | null;
  freeze: { allowed: boolean; max_days: number; earliest_start: string; latest_start: string; next_allowed_start: string | null };
};
export type SwitchPlan = { id: string; name: string; line: string; price: string };

type Step = "choose" | "rescue" | "freeze" | "switch" | "cancelled" | "switched" | "rescued" | "frozen";

const primary = "m-tap m-press w-full rounded-full px-4 text-[15px] font-bold disabled:opacity-60";
const secondary = "m-tap m-press w-full rounded-full px-4 text-[15px] font-semibold text-ink disabled:opacity-60";

export default function PlanChange({ opts, price, plans, startAt = "choose", label }:
  { opts: PlanChangeOptions; price: string; plans: SwitchPlan[]; startAt?: Step; label?: string }) {
  const [open, setOpen] = useState(false);
  return (
    <>
      {label ? (
        <button type="button" onClick={() => setOpen(true)} data-testid="plan-change-open"
                className="m-sub m-press font-semibold text-lime-text underline underline-offset-4">{label}</button>
      ) : (
        <div className="mt-4 border-t border-line pt-3">
          <button type="button" onClick={() => setOpen(true)} data-testid="plan-change-open"
                  className={secondary} style={{ background: "var(--accent-chip)" }}>
            Change or cancel plan
          </button>
          <p className="m-sub mt-2 text-center text-ink-2">
            Switch to another plan, or stop at the end of this {periodWord(opts.period)}.
          </p>
        </div>
      )}
      {open && <Flow opts={opts} price={price} plans={plans} startAt={startAt} onClose={() => setOpen(false)} />}
    </>
  );
}

function Flow({ opts, price, plans, startAt, onClose }:
  { opts: PlanChangeOptions; price: string; plans: SwitchPlan[]; startAt: Step; onClose: () => void }) {
  const router = useRouter();
  const [step, setStep] = useState<Step>(startAt);
  const [choice, setChoice] = useState<"switch" | "cancel">("switch");
  const [reasons, setReasons] = useState<string[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [pending, start] = useTransition();
  const [fromRescue, setFromRescue] = useState(false);
  const [offer, setOffer] = useState(opts.rescue_offer);
  const [pick, setPick] = useState<string>(plans[0]?.id ?? "");
  const f = opts.freeze;
  const [fStart, setFStart] = useState(f.earliest_start);
  const [fRet, setFRet] = useState(addDaysIso(f.earliest_start, Math.min(30, f.max_days)));
  const reason = reasons.join(", ");
  const today = opts.today;

  useEffect(() => {
    const k = (e: KeyboardEvent) => { if (e.key === "Escape") close(); };
    window.addEventListener("keydown", k); return () => window.removeEventListener("keydown", k);
  });
  const close = () => { onClose(); if (["cancelled", "switched", "rescued", "frozen"].includes(step)) router.refresh(); };

  const run = (action: string, args: Record<string, unknown>, then: (d: Record<string, unknown>) => void) => {
    setError(null);
    start(async () => {
      const r = await planChange(opts.membership_id, action, args);
      if (!r.ok) { setError(r.error ?? "That didn't work."); return; }
      then(r.data ?? {});
    });
  };

  const cancelNow = () => run("cancel", { reason }, () => setStep("cancelled"));
  const onContinue = () => {
    if (choice === "switch") { setStep("switch"); return; }
    run("rescue_seen", {}, (d) => {
      if (d.show) { setOffer(d.offer as typeof offer); setStep("rescue"); } else cancelNow();
    });
  };

  const fp = freezeProblem({ start: fStart, ret: fRet, maxDays: f.max_days, earliest: f.earliest_start,
    latest: f.latest_start, nextAllowed: f.next_allowed_start });
  const note = !fp ? chargeNote({ start: fStart, ret: fRet, renewsOn: opts.renews_on, price, todayIso: today }) : null;
  const picked = plans.find((p) => p.id === pick);
  const founding = foundingLine(opts.sold_cap);

  return (
    <>
      <div className="m-sheet-scrim" onClick={close} aria-hidden />
      <div role="dialog" aria-modal="true" aria-label="Change or cancel plan" className="m-sheet" data-testid="plan-change-sheet">
        <div className="m-sheet-grab" aria-hidden />
        <div className="m-sheet-body px-5 pb-8 pt-2">
          {step === "choose" && (
            <>
              <p className="m-title text-ink">What would you like to do?</p>
              <p className="m-sub mt-1 text-ink-2">Your {opts.plan_name} runs until {shortDay(opts.renews_on, today)} either way.</p>
              <div className="mt-4 space-y-2" role="radiogroup">
                <Option on={choice === "switch"} onPick={() => setChoice("switch")} title="Switch to another plan"
                        sub={`Starts when this ${periodWord(opts.period)} ends. No double charge.`} />
                <Option on={choice === "cancel"} onPick={() => setChoice("cancel")} title="Cancel my plan"
                        sub={`Keep booking until ${shortDay(opts.renews_on, today)}, then it stops.`} />
              </div>
              <p className="m-label mt-5 text-ink">Mind telling us why? (optional)</p>
              <div className="mt-2 flex flex-wrap gap-2">
                {REASON_CHIPS.map((c) => {
                  const on = reasons.includes(c);
                  return (
                    <button key={c} type="button" aria-pressed={on}
                            onClick={() => setReasons(on ? reasons.filter((x) => x !== c) : [...reasons, c])}
                            className="m-press rounded-full border px-3 py-1.5 text-[13px] font-medium text-ink"
                            style={on ? { background: "var(--accent-chip)", borderColor: "var(--ink)" } : { borderColor: "var(--line)" }}>
                      {c}
                    </button>
                  );
                })}
              </div>
              {error && <p className="m-sub mt-3 text-ink">{error}</p>}
              <button type="button" disabled={pending} onClick={onContinue} className={`${primary} mt-5`} style={accentSolid()}>
                {pending ? "One moment…" : "Continue"}
              </button>
              {f.allowed && (
                <button type="button" onClick={() => { setFromRescue(false); setStep("freeze"); }}
                        className="m-sub m-press mt-3 block w-full text-center font-semibold text-lime-text underline underline-offset-4">
                  Need a break instead? Freeze your plan
                </button>
              )}
              <button type="button" onClick={close} className={`${secondary} mt-2`}>Never mind, keep my plan</button>
            </>
          )}

          {step === "rescue" && offer === "freeze" && (
            <>
              <p className="m-title text-ink">Need a break? Freeze instead</p>
              <p className="m-sub mt-2 text-ink-2">
                Pause your {opts.plan_name} and pick the day you come back. You keep your place and your price.
              </p>
              {founding && (
                <p className="m-sub mt-3 rounded-xl px-3 py-2 text-ink" style={{ background: "var(--accent-chip)" }}>{founding}</p>
              )}
              {error && <p className="m-sub mt-3 text-ink">{error}</p>}
              <button type="button" onClick={() => { setFromRescue(true); setStep("freeze"); }} className={`${primary} mt-5`} style={accentSolid()}>
                Freeze my membership
              </button>
              <button type="button" onClick={() => setStep("switch")} className={`${secondary} mt-2`} style={{ background: "var(--accent-chip)" }}>
                Show me other plans
              </button>
              <button type="button" disabled={pending} onClick={cancelNow}
                      className="m-sub m-press mt-3 block w-full text-center text-ink-2 underline underline-offset-4">
                No thanks, cancel anyway
              </button>
            </>
          )}

          {step === "rescue" && offer === "free_class" && (
            <>
              <p className="m-title text-ink">Stay and get a free class on us</p>
              <p className="m-sub mt-2 text-ink-2">
                Keep your {opts.plan_name} and we&rsquo;ll add one extra class to your next {periodWord(opts.period)} when you renew.
              </p>
              {error && <p className="m-sub mt-3 text-ink">{error}</p>}
              <button type="button" disabled={pending} onClick={() => run("rescue_free_class", { reason }, () => setStep("rescued"))}
                      className={`${primary} mt-5`} style={accentSolid()}>
                Keep my plan + free class
              </button>
              <button type="button" onClick={() => setStep("switch")} className={`${secondary} mt-2`} style={{ background: "var(--accent-chip)" }}>
                Show me other plans
              </button>
              <button type="button" disabled={pending} onClick={cancelNow}
                      className="m-sub m-press mt-3 block w-full text-center text-ink-2 underline underline-offset-4">
                No thanks, cancel anyway
              </button>
            </>
          )}

          {step === "freeze" && (
            <>
              <p className="m-title text-ink">Freeze</p>
              <label className="m-label mt-4 block text-ink">Freeze starts
                <input type="date" value={fStart} min={f.earliest_start} max={f.latest_start}
                       onChange={(e) => setFStart(e.target.value)} data-testid="freeze-start"
                       className="mt-1 block w-full rounded-xl border border-line bg-surface px-3.5 py-2.5 text-[15px] text-ink" />
              </label>
              <label className="m-label mt-3 block text-ink">I&rsquo;ll be back on
                <input type="date" value={fRet} min={addDaysIso(fStart || f.earliest_start, 1)}
                       max={addDaysIso(fStart || f.earliest_start, f.max_days)}
                       onChange={(e) => setFRet(e.target.value)} data-testid="freeze-return"
                       className="mt-1 block w-full rounded-xl border border-line bg-surface px-3.5 py-2.5 text-[15px] text-ink" />
              </label>
              <p className="m-micro mt-2 text-ink-2">
                Up to {f.max_days} days.{!fp && <> {daysBetween(fStart, fRet)} days chosen.</>}
              </p>
              {fp ? (
                <p className="m-sub mt-3 text-ink">{fp}</p>
              ) : note && (
                <div className="mt-4 rounded-xl p-3" style={{ background: "var(--accent-chip)" }} data-testid="charge-note">
                  <p className="m-label text-ink">How you&rsquo;ll be charged</p>
                  {note.lines.map((l) => <p key={l} className="m-sub mt-1 text-ink">{l}</p>)}
                  <p className="m-sub mt-1 text-ink">
                    Classes you&rsquo;ve booked between {shortDay(fStart, today)} and {shortDay(addDaysIso(fRet, -1), today)} will be cancelled for you, with the credit back.
                  </p>
                </div>
              )}
              {error && <p className="m-sub mt-3 text-ink">{error}</p>}
              <button type="button" disabled={pending || !!fp}
                      onClick={() => run("freeze", { start: fStart, return: fRet, from_rescue: fromRescue, reason }, () => setStep("frozen"))}
                      className={`${primary} mt-5`} style={accentSolid()}>
                {pending ? "One moment…" : `Freeze until ${shortDay(fRet, today)}`}
              </button>
              <button type="button" onClick={() => setStep(fromRescue ? "rescue" : "choose")} className={`${secondary} mt-2`}>Back</button>
            </>
          )}

          {step === "switch" && (
            <>
              <p className="m-title text-ink">Switch plan</p>
              <p className="m-sub mt-1 text-ink-2">{switchLine(opts.renews_on, opts.plan_name, today)}</p>
              {plans.length === 0 ? (
                <p className="m-sub mt-4 text-ink">There are no other plans to switch to right now.</p>
              ) : (
                <div className="mt-4 space-y-2" role="radiogroup">
                  {plans.map((p) => (
                    <Option key={p.id} on={pick === p.id} onPick={() => setPick(p.id)} title={p.name} sub={p.line} right={p.price} />
                  ))}
                </div>
              )}
              <p className="m-micro mt-2 text-ink-3">Sale prices and codes apply when you pay.</p>
              {error && <p className="m-sub mt-3 text-ink">{error}</p>}
              <button type="button" disabled={pending || !picked}
                      onClick={() => run("switch", { plan_id: pick, reason }, () => setStep("switched"))}
                      className={`${primary} mt-5`} style={accentSolid()}>
                {pending ? "One moment…" : `Switch on ${shortDay(opts.renews_on, today)}`}
              </button>
              <button type="button" onClick={() => setStep("choose")} className={`${secondary} mt-2`}>Back</button>
            </>
          )}

          {step === "cancelled" && (
            <Done title={`Your plan stops on ${shortDay(opts.renews_on, today)}`} body={cancelledLine(opts.renews_on, today).replace(/^Your plan stops on [^.]+\. /, "")}
                  extra={`Changed your mind? You can undo this any time before ${shortDay(opts.renews_on, today)}.`}
                  action={{ label: "Undo, keep my plan", run: () => run("undo_cancel", {}, () => close()) }} pending={pending} error={error} onClose={close} />
          )}
          {step === "switched" && (
            <Done title={`Switching to ${picked?.name ?? "your new plan"}`} body={switchLine(opts.renews_on, opts.plan_name, today)}
                  extra="We've sent you an email with the details."
                  action={{ label: "Undo, keep my plan", run: () => run("undo_switch", {}, () => close()) }} pending={pending} error={error} onClose={close} />
          )}
          {step === "rescued" && (
            <Done title="Thank you for staying" body={`Your next ${periodWord(opts.period)} has one extra class, added when you renew on ${shortDay(opts.renews_on, today)}.`}
                  pending={pending} error={error} onClose={close} />
          )}
          {step === "frozen" && (
            <Done title={`Frozen until ${shortDay(fRet, today)}`} body={note ? note.lines.slice(1).join(" ") : ""}
                  extra="We'll email you 3 days before you're back." pending={pending} error={error} onClose={close} />
          )}
        </div>
      </div>
    </>
  );
}

function Option({ on, onPick, title, sub, right }: { on: boolean; onPick: () => void; title: string; sub: string; right?: string }) {
  return (
    <button type="button" role="radio" aria-checked={on} onClick={onPick}
            className="m-press flex w-full items-start gap-3 rounded-2xl border p-3 text-left"
            style={{ borderColor: on ? "var(--ink)" : "var(--line)", background: on ? "var(--accent-chip)" : "var(--surface)" }}>
      <span aria-hidden className="mt-0.5 h-5 w-5 shrink-0 rounded-full border-2"
            style={{ borderColor: on ? "var(--ink)" : "var(--ink-3)", borderWidth: on ? 6 : 2 }} />
      <span className="min-w-0 flex-1">
        <span className="block text-[15px] font-semibold leading-5 text-ink">{title}</span>
        <span className="m-sub block text-ink-2">{sub}</span>
      </span>
      {right && <span className="num shrink-0 text-[15px] font-semibold text-ink">{right}</span>}
    </button>
  );
}

function Done({ title, body, extra, action, pending, error, onClose }:
  { title: string; body: string; extra?: string; action?: { label: string; run: () => void }; pending: boolean; error: string | null; onClose: () => void }) {
  return (
    <div className="pt-2 text-center" data-testid="plan-change-done">
      <span aria-hidden className="mx-auto mb-3 flex h-14 w-14 items-center justify-center rounded-full text-[26px] text-ink"
            style={{ background: "var(--accent-chip)" }}>✓</span>
      <p className="m-title text-ink">{title}</p>
      {body && <p className="m-sub mt-2 text-ink-2">{body}</p>}
      {extra && <p className="m-sub mt-2 text-ink-2">{extra}</p>}
      {error && <p className="m-sub mt-3 text-ink">{error}</p>}
      {action && (
        <button type="button" disabled={pending} onClick={action.run} className={`${secondary} mt-5`} style={{ background: "var(--accent-chip)" }}>
          {action.label}
        </button>
      )}
      <button type="button" onClick={onClose} className={`${primary} mt-2`} style={accentSolid()}>Done</button>
    </div>
  );
}

/** My plan while cancelling or switching: one "Keep my plan". */
export function KeepPlan({ membershipId, action }: { membershipId: string; action: "undo_cancel" | "undo_switch" }) {
  const router = useRouter();
  const [pending, start] = useTransition();
  const [error, setError] = useState<string | null>(null);
  return (
    <div className="mt-3">
      <button type="button" disabled={pending} data-testid="keep-plan"
              onClick={() => start(async () => { const r = await planChange(membershipId, action); if (!r.ok) setError(r.error ?? null); else router.refresh(); })}
              className="m-tap m-press rounded-full px-4 text-[14px] font-bold disabled:opacity-60" style={accentSolid()}>
        {pending ? "One moment…" : "Keep my plan"}
      </button>
      {error && <p className="m-sub mt-2 text-ink">{error}</p>}
    </div>
  );
}

/** My plan while frozen (3c): change the return date, or come back early. */
export function FreezeControls({ membershipId, start, ret, maxDays, today, scheduled }:
  { membershipId: string; start: string; ret: string; maxDays: number; today: string; scheduled: boolean }) {
  const router = useRouter();
  const [pending, go] = useTransition();
  const [editing, setEditing] = useState(false);
  const [newRet, setNewRet] = useState(ret);
  const [error, setError] = useState<string | null>(null);
  const call = (action: string, args: Record<string, unknown> = {}) => go(async () => {
    setError(null);
    const r = await planChange(membershipId, action, args);
    if (!r.ok) setError(r.error ?? null); else { setEditing(false); router.refresh(); }
  });
  const minRet = addDaysIso(start > today ? start : today, 1);
  return (
    <div className="mt-3 space-y-2" data-testid="freeze-controls">
      {editing ? (
        <div>
          <input type="date" value={newRet} min={minRet} max={addDaysIso(start, maxDays)}
                 onChange={(e) => setNewRet(e.target.value)} className="block w-full rounded-xl border border-line bg-surface px-3.5 py-2.5 text-[15px] text-ink" />
          <button type="button" disabled={pending} onClick={() => call("change_return", { return: newRet })}
                  className={`${primary} mt-2`} style={accentSolid()}>Back on {shortDay(newRet, today)}</button>
        </div>
      ) : (
        <button type="button" onClick={() => setEditing(true)} className={secondary} style={{ background: "var(--accent-chip)" }}>
          Change my return date
        </button>
      )}
      <button type="button" disabled={pending} onClick={() => call("unfreeze")}
              className="m-sub m-press block w-full text-center font-semibold text-lime-text underline underline-offset-4">
        {scheduled ? "Call off the freeze" : "Come back early, unfreeze now"}
      </button>
      {error && <p className="m-sub text-ink">{error}</p>}
    </div>
  );
}
