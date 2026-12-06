import Link from "next/link";
import { formatMoney } from "@/lib/format-money";
import { RULE_LABEL, ACTION_LABEL, slotLabel, ruleSentence, outcomeLine, type DemandLayer } from "@/lib/demand";

/**
 * Decision 137: the list view of the Demand layer's actions, on the Growth part
 * of Retention. The same recommendations the Schedule badges; each opens the
 * Demand layer, where the one-tap actions live.
 */
export default function DemandActionsList({ layer, timeFormat, currency }: {
  layer: DemandLayer; timeFormat: "12h" | "24h"; currency: string;
}) {
  const money = (c: number) => formatMoney(c, currency);
  const done = (dow: number, hr: number, key: string) =>
    layer.slots.find((s) => s.dow === dow && s.hr === hr && s.type_key === key)?.done ?? null;
  return (
    <section className="s-card mb-6 p-5" data-testid="demand-list">
      <div className="mb-1 flex items-baseline justify-between gap-3">
        <h2 className="s-head">Timetable actions this week</h2>
        <Link href="/schedule?layer=demand" className="text-[13px] text-lime-text underline underline-offset-4">Open the Demand layer</Link>
      </div>
      <p className="mb-3 text-[12px] leading-4 text-ink-3">
        From each slot&rsquo;s last 4 weeks with classes, launch week left out. Nothing changes until you tap.
      </p>
      {layer.actions.length === 0 ? (
        <p className="text-[13px] text-ink-2">Nothing to change this week.</p>
      ) : (
        <ul className="divide-y divide-line">
          {layer.actions.map((a) => {
            const d = done(a.dow, a.hr, a.type_key);
            return (
              <li key={`${a.dow}-${a.hr}-${a.type_key}`} className="py-2">
                <p className="text-[13px] text-ink">
                  <span className="font-medium">{RULE_LABEL[a.rule]}:</span> {slotLabel(a, timeFormat)}
                  {d && <span className="ml-1 text-lime-text">Done: {ACTION_LABEL[d.action]}</span>}
                </p>
                <p className="text-[12px] leading-[17px] text-ink-2">{ruleSentence(a.rule, a.evidence, { money, format: timeFormat })}</p>
              </li>
            );
          })}
        </ul>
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
