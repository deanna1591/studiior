import Link from "next/link";
import { formatMoney } from "@/lib/format-money";
import { RULE_LABEL, slotLabel, slotHref, ruleSentence, outcomeLine, doneSummary, doneLine, type DemandLayer } from "@/lib/demand";

/**
 * Decision 137: the list view of the Demand layer's actions, on the Growth part
 * of Retention. The same recommendations the Schedule badges; each opens the
 * Demand layer, where the one-tap actions live.
 */
export default function DemandActionsList({ layer, timeFormat, currency }: {
  layer: DemandLayer; timeFormat: "12h" | "24h"; currency: string;
}) {
  const money = (c: number) => formatMoney(c, currency);
  // Decision 137 (a): a slot acted on this week has left layer.actions; the
  // done ones sit behind one line that expands.
  const done = layer.done_this_week ?? [];
  return (
    <section className="s-card mb-6 p-5" data-testid="demand-list">
      <div className="mb-1 flex items-baseline justify-between gap-3">
        <h2 className="s-head">Classes to promote this week</h2>
        <Link href="/schedule?layer=demand" className="text-[13px] text-lime-text underline underline-offset-4">Open the Demand layer</Link>
      </div>
      <p className="mb-3 text-[12px] leading-4 text-ink-3">
        From each slot&rsquo;s last 4 weeks with classes, launch week left out. Nothing is sent until you press Send.
      </p>
      {layer.actions.length === 0 ? (
        <p className="text-[13px] text-ink-2">No class to promote this week.</p>
      ) : (
        <ul className="divide-y divide-line">
          {layer.actions.map((a) => {
            return (
              <li key={`${a.dow}-${a.hr}-${a.type_key}`} className="py-2">
                <Link href={slotHref(a)} className="text-[13px] text-ink hover:underline underline-offset-4" data-testid="demand-list-row">
                  <span className="font-medium">{RULE_LABEL[a.rule]}:</span> {slotLabel(a, timeFormat)}
                </Link>
                <p className="text-[12px] leading-[17px] text-ink-2">{ruleSentence(a.rule, a.evidence, { money, format: timeFormat })}</p>
              </li>
            );
          })}
        </ul>
      )}
      {done.length > 0 && (
        <details className="mt-2" data-testid="demand-list-done">
          <summary className="cursor-pointer text-[13px] text-lime-text">{doneSummary(done.length)}</summary>
          <ul className="mt-1.5 space-y-1 text-[12px] leading-[17px] text-ink-2">
            {done.map((d, i) => <li key={i}><Link href={slotHref(d.slot)} className="hover:text-ink">{doneLine(d, { format: timeFormat, tz: layer.timezone })}</Link></li>)}
          </ul>
        </details>
      )}
      {layer.outcomes.some((o) => o.ready) && (
        <ul className="mt-3 space-y-1 text-[12px] text-ink-2">
          {layer.outcomes.filter((o) => o.ready).map((o, i) => (
            <li key={i}>{slotLabel(o.slot, timeFormat)}. {outcomeLine(o)}</li>
          ))}
        </ul>
      )}
    </section>
  );
}
