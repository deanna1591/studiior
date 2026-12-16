import Link from "next/link";
import type { createClient } from "@/lib/supabase/server";
import { Block, BlockEmpty, BlockError } from "@/components/dashboard/block";
import { ChartWords, RangeLine } from "@/components/charts";
import { money } from "@/lib/dashboard";
import { planDate } from "@/lib/class-plan";
import { monthName } from "@/lib/pay-overview";
import { shortMoney } from "@/lib/owner-overview";
import { breakEven, resultLine, type ActionListData } from "@/lib/action-drafts";
import ActionList, { AllowAgain, RefreshReview } from "./action-list";

/**
 * Decision 149: "This week's actions", at the top of the Dashboard and of
 * Retention. Owners and managers only; owner_actions_list refuses everyone else.
 * `full` adds the projection and what earlier actions did.
 */
export function ActionListWait() {
  return (
    <section className="mb-6" aria-busy="true">
      <h2 className="s-head mb-3">This week&rsquo;s actions</h2>
      <div className="panel p-4 text-[13px] text-ink-2">Working out the numbers…</div>
    </section>
  );
}

export default async function ActionListSection({ supabase, studioId, full = false }: {
  supabase: ReturnType<typeof createClient>; studioId: string; full?: boolean;
}) {
  const { data, error } = await supabase.rpc("owner_actions_list", { p_studio_id: studioId });
  const l = data as unknown as ActionListData | null;
  if (error || !l) {
    return <section className="mb-6"><h2 className="s-head mb-3">This week&rsquo;s actions</h2><BlockError what="action list" message={error?.message ?? "no answer"} /></section>;
  }
  const m = (c: number) => money(c, l.currency);
  const far = l.actions.length > 0 ? breakEven(l.projection, m) : null;
  const p = l.projection;
  return (
    <section className="mb-8" data-testid="action-list">
      <div className="mb-3 flex flex-wrap items-start justify-between gap-x-4 gap-y-2">
        <div className="min-w-0 flex-1 basis-72">
          <h2 className="s-head">This week&rsquo;s actions</h2>
          <p className="mt-1 text-[12px] leading-[17px] text-ink-2">
            Gains are estimates worked out from your own numbers. Nothing is sent or changed until you do it.
          </p>
        </div>
        <RefreshReview can={l.can_refresh} pending={l.review?.status === "pending"} />
      </div>
      {l.review?.summary && l.actions.length > 0 && (
        <div className="mb-3 max-w-[76ch]" data-testid="review-summary">
          <p className="text-[14px] leading-[21px] text-ink">{l.review.summary}</p>
        </div>
      )}
      {far && <p className="mb-3 max-w-[76ch] text-[13px] leading-[19px] text-ink-2" data-testid="break-even">{far}</p>}
      {l.actions.length === 0 ? (
        <BlockEmpty>
          {l.review ? "Nothing open. The next review runs on Monday morning." : "The first review runs on Monday at 5 in the morning: 3 to 5 things worth doing, with the steps and what each could bring."}
        </BlockEmpty>
      ) : <ActionList actions={l.actions} currency={l.currency} />}
      {l.review?.status === "written" && l.actions.length > 0 && l.actions.every((a) => a.words === "written") && (
        <p className="mt-2 text-[12px] leading-[17px] text-ink-2">
          {l.review.why_written === "ai_cap" ? "AI has reached its limit for the month, so the app wrote this list itself." : "The app wrote this list itself, without AI."}
        </p>
      )}

      {!full ? (
        (p || l.done.length > 0) && (
          <p className="mt-3 text-[13px]"><Link href="/retention#actions-results" className="text-lime-text underline-offset-4 hover:underline">See the projection and what earlier actions did</Link></p>
        )
      ) : (
        <div id="actions-results" className="mt-4 grid scroll-mt-20 grid-cols-1 gap-3 xl:grid-cols-2">
          {p && (
            <Block title="Profit a month, estimate">
              <RangeLine format={m} axis={(v) => (v < 0 ? "−" : "") + shortMoney(Math.abs(v), m)}
                base={{ name: "If nothing changes", value: p.base_cents }}
                range={p.high_cents > 0 ? { name: "With this week's actions done", low: p.base_cents + p.low_cents, high: p.base_cents + p.high_cents } : null}
                points={["Now", ...p.months.map((d) => monthName(d, true))]} titles={["Now", ...p.months.map((d) => monthName(d))]} />
              <ChartWords head={["Month", "If nothing changes", "With the actions, low", "With the actions, high"]}
                note="An estimate. Class income less coach pay, averaged over the last 4 full weeks. Ideas without a figure, and anything that would lower your core classes, are left out."
                rows={p.months.map((d) => [monthName(d), signed(p.base_cents, m), signed(p.base_cents + p.low_cents, m), signed(p.base_cents + p.high_cents, m)])}>
                {p.high_cents > 0
                  ? `At the pace of the last 4 full weeks the studio makes ${signed(p.base_cents, m)} a month. With the actions done it would be between ${signed(p.base_cents + p.low_cents, m)} and ${signed(p.base_cents + p.high_cents, m)}.`
                  : `At the pace of the last 4 full weeks the studio makes ${signed(p.base_cents, m)} a month. None of the actions has a figure yet, so there is no second line.`}
              </ChartWords>
            </Block>
          )}
          <Block title="Predicted and actual">
            {l.done.length === 0 ? <BlockEmpty>When you finish an action, the app measures the 4 weeks after it against the 4 weeks before, and shows both here.</BlockEmpty> : (
              <ul data-testid="done-actions">
                {l.done.map((d) => (
                  <li key={d.id} className="border-b border-line py-2 last:border-0">
                    <p className="text-[13px] font-medium leading-[18px] text-ink">{d.title}</p>
                    <p className="text-[12px] leading-[17px] text-ink-2">Done {planDate(d.closed_on)}. {resultLine(d, m, planDate)}</p>
                  </li>
                ))}
              </ul>
            )}
            {l.done.some((d) => d.result) && <p className="mt-2 text-[12px] leading-[17px] text-ink-2">Other things change at the same time, so this shows what changed, not what caused it.</p>}
            {l.never.length > 0 && (
              <details className="mt-3"><summary className="cursor-pointer text-[12px] leading-4 text-lime-text">Not suggested again ({l.never.length})</summary>
                <ul className="mt-1.5 space-y-1.5">{l.never.map((n) => <li key={n.id} className="flex items-baseline justify-between gap-3 text-[12px] leading-[17px] text-ink-2"><span>{n.title}</span><AllowAgain id={n.id} /></li>)}</ul>
              </details>
            )}
          </Block>
        </div>
      )}
    </section>
  );
}
const signed = (c: number, m: (c: number) => string) => (c < 0 ? `−${m(-c)}` : m(c));
