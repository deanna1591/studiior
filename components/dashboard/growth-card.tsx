"use client";

import Link from "next/link";
import { useFormState, useFormStatus } from "react-dom";
import { Block, BlockEmpty, Narrative } from "@/components/dashboard/block";
import { applyGrowthTier, type GrowthState } from "@/app/staff/growth-actions";
import { moveTitle, type ClassPlan } from "@/lib/class-plan";
import { formatMoney } from "@/lib/format-money";

/**
 * Decision 147 — the dashboard's growth card: the week's summary and the top
 * moves, with the tap itself on the Growth page. It replaced the Decision 106
 * Make core and Make flex list, which had no fixed count. ApplyForm stays for
 * the class sheet.
 */

function SubmitPill({ label }: { label: string }) {
  const { pending } = useFormStatus();
  return (
    <button disabled={pending}
      className="rounded border border-line-2 px-2 py-0.5 text-[12px] text-ink-2 hover:text-ink disabled:opacity-50">
      {pending ? "…" : label}
    </button>
  );
}

export function ApplyForm({ occId, tier, scope, label, raise = false }: {
  occId: string; tier: string; scope: "week" | "series"; label: string; raise?: boolean;
}) {
  const [state, action] = useFormState<GrowthState, FormData>(applyGrowthTier, null);
  return (
    <form action={action} className="contents">
      <input type="hidden" name="occurrence_id" value={occId} />
      <input type="hidden" name="tier" value={tier} />
      <input type="hidden" name="scope" value={scope} />
      {raise && <input type="hidden" name="raise_budget" value="1" />}
      <SubmitPill label={label} />
      {state && "error" in state && <span className="text-[11px] text-coral">{state.error}</span>}
    </form>
  );
}

/** The week in words and the moves worth the most; they are applied on Growth. */
export default function GrowthCard({ plan, summary, timeFormat, error }: {
  plan: ClassPlan | null;
  summary: string | null;
  timeFormat: "12h" | "24h";
  error: string | null;
}) {
  const money = (c: number) => formatMoney(Math.round(c / 100) * 100, plan?.currency ?? "PHP");
  return (
    <Block title="Which classes earn" error={error}
           hint="Profit by class, and the changes worth the most. Nothing changes until you tap.">
      {!plan || plan.totals.weeks < 4 ? (
        <BlockEmpty cta={{ href: "/retention#growth", label: "Open Growth" }}>
          Suggestions start after 4 full weeks of classes.
        </BlockEmpty>
      ) : (
        <>
          {summary && <Narrative text={summary} />}
          {plan.moves.length === 0 ? (
            <p className="text-[13px] text-ink-2">No change would clearly earn more this week.</p>
          ) : (
            <ul>
              {plan.moves.slice(0, 3).map((m) => (
                <li key={m.key} className="flex items-baseline justify-between gap-3 border-b border-line py-2 last:border-0">
                  <span className="min-w-0 text-[13px] leading-[19px] text-ink">{moveTitle(m, timeFormat)}</span>
                  <span className="shrink-0 text-[12px] text-ink-2">about <span className="num">{money(m.gain_cents)}</span> a month</span>
                </li>
              ))}
            </ul>
          )}
          <Link href="/retention#growth" className="mt-2 inline-block text-[13px] text-lime-text underline-offset-4 hover:underline">Open Growth</Link>
        </>
      )}
    </Block>
  );
}
