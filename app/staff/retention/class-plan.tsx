"use client";

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { buttonClass, buttonQuietClass } from "@/components/ui";
import { formatMoney } from "@/lib/format-money";
import {
  PLAN_LABEL, planSlot, planDate, moveTitle, moveReason, moveScope, moveTells, moveButton, planDone, slotLine, comingLine,
  type ClassPlan, type PlanMove, type PlanSlotRow, type PlanLabel,
} from "@/lib/class-plan";
import { applyPlanMove } from "./class-plan-actions";

/**
 * Decision 147: what each slot earns, the five moves worth the most, and the
 * week in words. Every figure comes from class_plan; a move applies only when
 * tapped, and the database works it out again first.
 */
type Fmt = "12h" | "24h";
const CHIP: Record<PlanLabel, { bg: string; mark: string }> = {
  earning: { bg: "var(--lime-tint)", mark: "▲" }, losing: { bg: "var(--coral-tint)", mark: "▼" },
  even: { bg: "var(--amber-tint)", mark: "■" }, idle: { bg: "var(--line-2)", mark: "–" }, early: { bg: "var(--line-2)", mark: "–" },
};

function Move({ m, money, format, holding, onDone }: {
  m: PlanMove; money: (c: number) => string; format: Fmt; holding: number; onDone: (line: string) => void;
}) {
  const router = useRouter();
  const [from, setFrom] = useState(m.first);
  const [ask, setAsk] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; message: string } | null>(null);
  const [pending, start] = useTransition();
  const none = !m.dates.some((d) => d >= from);
  return (
    <li className="rounded border border-line bg-surface p-3" data-testid="plan-move">
      <div className="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-1">
        <p className="min-w-0 flex-1 basis-60 text-[14px] font-semibold leading-5 text-ink">{moveTitle(m, format)}</p>
        <p className="text-[13px] font-medium text-ink">about <span className="num">{money(m.gain_cents)}</span> more a month</p>
      </div>
      <p className="mt-1 text-[13px] leading-[19px] text-ink-2">{moveReason(m, { money, format, holding })}</p>
      {msg?.ok ? (
        <p className="mt-2 text-[13px] text-lime-text" role="status">{msg.message}</p>
      ) : (
        <>
          <div className="mt-2 flex flex-wrap items-center gap-2">
            <label className="flex items-center gap-2 text-[13px] text-ink-2">From
              <input type="date" value={from} min={m.first} max={m.last} disabled={pending} onChange={(e) => { setFrom(e.target.value || m.first); setAsk(false); }}
                     className="rounded border border-line bg-surface px-2 py-1 text-[13px] text-ink" />
            </label>
            {!ask && <button type="button" disabled={pending || none} onClick={() => setAsk(true)} className={buttonQuietClass}>{moveButton(m)}</button>}
          </div>
          <p className="mt-1.5 text-[12px] leading-[17px] text-ink-2">{moveScope(m, from)}</p>
          {ask && (
            <div className="mt-2 rounded border border-line bg-paper p-2.5">
              <p className="text-[13px] leading-[18px] text-ink">{moveTells(m)}</p>
              <div className="mt-2 flex flex-wrap gap-2">
                <button type="button" disabled={pending} className={buttonClass} data-testid="plan-apply"
                        onClick={() => start(async () => { const r = await applyPlanMove(m.key, from); setMsg(r); setAsk(false); if (r.ok) { onDone(`${moveTitle(m, format)}. ${r.message}`); router.refresh(); } })}>
                  {pending ? "Changing…" : `Yes, ${moveButton(m).toLowerCase()}`}
                </button>
                <button type="button" disabled={pending} className={buttonQuietClass} onClick={() => setAsk(false)}>Not now</button>
              </div>
            </div>
          )}
          {msg && <p className="mt-2 text-[13px] text-ink" role="status">{msg.message}</p>}
        </>
      )}
    </li>
  );
}

function Slot({ s, money, format }: { s: PlanSlotRow; money: (c: number) => string; format: Fmt }) {
  const signed = (c: number) => (c < 0 ? `−${money(-c)}` : money(c));
  return (
    <li className="grid grid-cols-[minmax(0,1fr)_auto] gap-x-3 border-b border-line py-2 last:border-0">
      <span className="min-w-0">
        <span className="block text-[13px] font-medium leading-[18px] text-ink">{planSlot(s, format)}</span>
        <span className="block text-[12px] leading-[17px] text-ink-2">{slotLine(s)}</span>
      </span>
      <span className="text-right">
        <span className="inline-block rounded-sm px-1.5 text-[11px] leading-[18px] text-ink" style={{ background: CHIP[s.label].bg }}>
          <span aria-hidden>{CHIP[s.label].mark}</span> {PLAN_LABEL[s.label]}
        </span>
        {s.costed > 0 && s.per_class_cents !== null && (
          <span className="block text-[12px] leading-[17px] text-ink-2">
            <span className="num text-ink">{signed(s.per_class_cents)}</span> a class, <span className="num text-ink">{signed(s.per_month_cents)}</span> a month
          </span>
        )}
      </span>
    </li>
  );
}

export default function ClassPlanSection({ plan, summary, timeFormat }: {
  plan: ClassPlan; summary: { text: string | null; source: string | null } | null; timeFormat: Fmt;
}) {
  // Whole pesos: these are estimates and shares of a pack, not receipts.
  const money = (c: number) => formatMoney(Math.round(c / 100) * 100, plan.currency);
  const [all, setAll] = useState(false);
  // A move that is done leaves the list, so what happened is said above it.
  const [doneLine, setDoneLine] = useState<string | null>(null);
  const t = plan.totals;
  const net = t.income_cents - t.pay_cents;
  const costed = plan.slots.filter((s) => s.costed > 0);
  const idle = plan.slots.length - costed.length;
  const short = costed.length > 10 ? [...costed.slice(0, 5), ...costed.slice(-5)] : costed;
  const ready = t.weeks >= 4;
  const tiles: [string, string, string | null][] = [
    ["Class income", money(t.income_cents), `${t.seats} seats, ${t.free_seats} free`],
    ["Coach pay", money(t.pay_cents), `${money(t.holding_cents)} of it holding fees`],
    [net < 0 ? "Loss" : "Profit", money(Math.abs(net)), "income less coach pay"],
    ["Classes ran", `${t.ran} of ${t.sched}`, `${idle} of ${plan.slots.length} slots cost and earned nothing`],
  ];
  return (
    <section id="growth" className="s-card mb-6 scroll-mt-20 p-5" data-testid="class-plan">
      <h2 className="s-head">Which classes earn</h2>
      <p className="mb-3 mt-1 text-[12px] leading-4 text-ink-3">
        {plan.from && plan.to ? `${planDate(plan.from)} to ${planDate(plan.to)}. ` : ""}
        Launch week, Christmas and New Year weeks, privates and creator sessions are left out. Nothing changes until you tap.
      </p>
      {summary?.text && (
        <div className="mb-4 rounded border-l-2 border-line-2 bg-paper px-3 py-2.5" data-testid="plan-summary">
          <p className="text-[14px] leading-[21px] text-ink">{summary.text}</p>
          <p className="mt-1 text-[11px] text-ink-3">{summary.source === "ai" ? "Written by AI from the numbers below, once a week." : "Written from the numbers below."}</p>
        </div>
      )}
      <dl className="mb-5 grid grid-cols-2 gap-2 lg:grid-cols-4">
        {tiles.map(([l, v, sub]) => (
          <div key={l} className="rounded border border-line bg-surface px-3 py-2.5">
            <dt className="text-[12px] text-ink-2">{l}</dt>
            <dd className="mt-0.5 text-[20px] font-semibold leading-6 text-ink">{v}</dd>
            {sub && <dd className="mt-0.5 text-[12px] leading-4 text-ink-2">{sub}</dd>}
          </div>
        ))}
      </dl>

      <h3 className="text-[14px] font-semibold text-ink">Moves worth making this week</h3>
      {comingLine(plan.coming) && <p className="mb-2 mt-0.5 text-[12px] leading-[17px] text-ink-2">{comingLine(plan.coming)} Gains are estimates.</p>}
      {doneLine && <p className="mb-2 text-[13px] text-lime-text" role="status" data-testid="plan-done-line">{doneLine}</p>}
      {plan.moves.length === 0 ? (
        <p className="text-[13px] leading-[19px] text-ink-2">
          {ready ? "No change would clearly earn more this week." : "Not enough weeks yet. Suggestions start after 4 full weeks of classes."}
        </p>
      ) : (
        <ul className="space-y-2">{plan.moves.map((m) => <Move key={m.key} m={m} money={money} format={timeFormat} holding={plan.holding_fee_cents} onDone={setDoneLine} />)}</ul>
      )}
      {plan.done.length > 0 && (
        <details className="mt-3"><summary className="cursor-pointer text-[13px] text-lime-text">Done lately ({plan.done.length})</summary>
          <ul className="mt-1.5 space-y-1 text-[12px] leading-[17px] text-ink-2">{plan.done.map((d) => <li key={d.at}>{planDone(d, timeFormat)}</li>)}</ul>
        </details>
      )}

      {costed.length > 0 && (
        <>
          <h3 className="mt-5 text-[14px] font-semibold text-ink">{all || costed.length <= 10 ? "Every slot that cost or earned" : "The best and the worst five"}</h3>
          <ul className="mt-1">{(all ? costed : short).map((s) => <Slot key={`${s.dow}-${s.hr}-${s.type_key}`} s={s} money={money} format={timeFormat} />)}</ul>
          {costed.length > 10 && (
            <button type="button" onClick={() => setAll((v) => !v)} aria-expanded={all} className="mt-2 text-[13px] text-lime-text underline-offset-4 hover:underline">
              {all ? "Show fewer" : `Show all ${costed.length}`}
            </button>
          )}
        </>
      )}
    </section>
  );
}
