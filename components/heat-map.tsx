"use client";

import { useState } from "react";
import { hourLabel, DOW_LONG } from "@/lib/demand";
import { typeWords, PLAN_LABEL } from "@/lib/class-plan";
import { hourFacts, type HourCell } from "@/lib/owner-overview";
import { formatMoney } from "@/lib/format-money";

/**
 * Decision 148: the week by weekday and hour, coloured by what each hour made.
 * Colour never stands alone: every square carries a sign. Tap one for its fill
 * and its pesos.
 */
const LOOK: Record<HourCell["label"], { bg: string; mark: string; border?: string }> = {
  earning: { bg: "var(--lime)", mark: "▲" }, even: { bg: "var(--amber)", mark: "■" }, losing: { bg: "var(--coral-fill)", mark: "▼" },
  idle: { bg: "var(--line)", mark: "–" }, early: { bg: "var(--surface)", mark: "?", border: "1px dashed var(--ink-3)" },
};
const ORDER: HourCell["label"][] = ["earning", "even", "losing", "early", "idle"];
const NAME = { ...PLAN_LABEL, early: "Not enough data" };
const DAYS = [1, 2, 3, 4, 5, 6, 7];

export default function HeatMap({ hours, currency, timeFormat }: { hours: HourCell[]; currency: string; timeFormat: "12h" | "24h" }) {
  const [at, setAt] = useState<string | null>(null);
  const cells = new Map(hours.map((h) => [`${h.dow}-${h.hr}`, h]));
  const used = hours.map((h) => h.hr);
  const rows = Array.from({ length: Math.max(...used) - Math.min(...used) + 1 }, (_, i) => Math.min(...used) + i);
  const open = at ? cells.get(at) : undefined;
  const m = (c: number) => formatMoney(Math.round(c / 100) * 100, currency);
  return (
    <>
      <div className="grid gap-[3px]" style={{ gridTemplateColumns: "44px repeat(7, minmax(0, 1fr))" }} data-testid="heat-map">
        <span />
        {DAYS.map((d) => <span key={d} className="pb-0.5 text-center text-[11px] leading-4 text-ink-2">{DOW_LONG[d].slice(0, 3)}</span>)}
        {rows.map((hr) => [
          <span key={hr} className="num self-center pr-1.5 text-right text-[11px] leading-4 text-ink-2">{hourLabel(hr, timeFormat)}</span>,
          ...DAYS.map((d) => {
            const k = `${d}-${hr}`, h = cells.get(k);
            if (!h) return <span key={k} className="h-8" />;
            const look = LOOK[h.label];
            return (
              <button key={k} type="button" onClick={() => setAt(at === k ? null : k)} aria-pressed={at === k}
                aria-label={`${DOW_LONG[d]} ${hourLabel(hr, timeFormat)}: ${NAME[h.label]}. ${hourFacts(h, m).join(", ")}`}
                title={`${DOW_LONG[d]} ${hourLabel(hr, timeFormat)}: ${NAME[h.label]}`}
                className={`h-8 rounded text-[11px] leading-none text-ink ${at === k ? "ring-2 ring-ink ring-offset-1" : ""}`}
                style={{ background: look.bg, border: look.border }}>
                <span aria-hidden>{look.mark}</span>
              </button>
            );
          }),
        ])}
      </div>
      <div className="mt-3 min-h-[60px] rounded border border-line bg-paper px-3 py-2.5 text-[13px] leading-[19px]" role="status">
        {open ? (
          <>
            <p className="font-medium text-ink">{DOW_LONG[open.dow]} {hourLabel(open.hr, timeFormat)}, {open.types.map(typeWords).join(" and ")}: {NAME[open.label]}</p>
            <p className="text-ink-2">{hourFacts(open, m).join(". ")}.</p>
          </>
        ) : <p className="text-ink-2">Tap a square to see how full that hour was and what it made.</p>}
      </div>
      <ul className="mt-3 flex flex-wrap gap-x-4 gap-y-1">
        {ORDER.map((l) => (
          <li key={l} className="flex items-center gap-1.5 text-[12px] leading-4 text-ink-2">
            <span className="grid h-4 w-4 place-items-center rounded-sm text-[9px] text-ink" style={{ background: LOOK[l].bg, border: LOOK[l].border }} aria-hidden>{LOOK[l].mark}</span>{NAME[l]}
          </li>
        ))}
      </ul>
    </>
  );
}
