import { money } from "@/lib/dashboard";
import { Block } from "@/components/dashboard/block";
import { chartBars, changeFrom, monthName, projectionNotes, type PayOverview, type OverviewMonth } from "@/lib/pay-overview";

/**
 * Decision 146: what coaches cost, at the top of the Pay page. Owners and
 * managers only; the database refuses everyone else. Every figure is read from
 * the pay lines and the revenue page's own reader. Drawn in plain HTML like the
 * dashboard, with no chart library.
 */
export default function PayOverviewView({ o }: { o: PayOverview }) {
  const m = (cents: number) => money(cents, o.currency);
  const now = o.months[o.months.length - 1];
  const before = o.months[o.months.length - 2];
  const change = changeFrom(now.total_cents, before.total_cents);
  const lastName = monthName(before.month);
  const byMonth = [...o.months].reverse().map((x) => ({ ...x, rows: o.rows.filter((r) => r.month === x.month) }));

  return (
    <div className="max-w-5xl space-y-4" data-testid="pay-overview">
      <div className="grid grid-cols-1 gap-3 md:grid-cols-3">
        <Card label={`${monthName(now.month)} so far`} value={m(now.total_cents)}>
          {now.paid_classes} paid {now.paid_classes === 1 ? "class" : "classes"}
          {now.average_cents != null && <>, {m(now.average_cents)} each on average</>}
        </Card>
        <Card label={lastName} value={m(before.total_cents)}>
          {change.word === "same"
            ? "The same as this month so far"
            : <>This month so far is <span className="num text-ink">{m(Math.abs(change.diff))}</span> {change.word}
                {change.pct != null && <> ({change.pct > 0 ? "+" : "−"}{Math.abs(change.pct)}%)</>}</>}
        </Card>
        <Card label={`${monthName(now.month)}, projected`} value={m(o.projection.projected_cents)} projected>
          {m(now.total_cents)} so far plus {m(o.projection.remaining_cents)} expected.{" "}
          {projectionNotes(o.projection).join(" ")}
        </Card>
      </div>

      <Block title="Coach pay, last 6 months"><Chart o={o} /></Block>

      <Block title="What pay went to">
        <Breakdown months={o.months} m={m} />
        <p className="mt-3 text-[11px] leading-4 text-ink-3">
          Holding fees are for core classes with nobody in them. Other is conversion bonuses, adjustments and cancelled classes that were still paid.
        </p>
      </Block>

      <Block title="Coach pay as a share of class income">
        <div className="grid grid-cols-1 gap-5 md:grid-cols-2">
          {o.share.map((s) => (
            <div key={s.month}>
              <p className="text-[12px] leading-4 text-ink-2">{monthName(s.month)}{s.month === now.month ? " so far" : ""}</p>
              <p className="kpi-figure mt-1">{s.pct == null ? "No income yet" : `${s.pct}%`}</p>
              <p className="mt-1 text-[12px] leading-[17px] text-ink-2">
                {m(s.pay_cents)} of coach pay against {m(s.income_cents)} of class income
              </p>
              {s.sources.length > 0 && (
                <ul className="mt-2 space-y-0.5">
                  {s.sources.map((x) => (
                    <li key={x.label} className="flex justify-between gap-3 text-[12px] leading-[17px] text-ink-2">
                      <span>{x.label}</span><span className="num text-ink">{m(x.cents)}</span>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          ))}
        </div>
        <p className="mt-3 text-[11px] leading-4 text-ink-3">
          Class income is memberships, class packs, trials, drop-ins, private sessions and reservation fees, on the day they were paid, before refunds.
          Gift cards, merchandise and anything else are not counted. A pack counts in full in the month it was bought, even when its classes are taken later.
        </p>
      </Block>

      <Block title="By month and coach">
        {byMonth.map((x, i) => (
          <details key={x.month} open={i < 2} className="border-b border-line py-2 last:border-0">
            <summary className="flex cursor-pointer items-baseline justify-between gap-3 py-1 text-[13px] text-ink">
              <span className="font-medium">{monthName(x.month)}</span>
              <span className="num">{m(x.total_cents)}</span>
            </summary>
            {x.rows.length === 0 ? (
              <p className="py-1.5 text-[12px] text-ink-3">No coach pay in this month.</p>
            ) : (
              <table className="mt-1 w-full text-[13px]">
                <thead>
                  <tr className="text-left text-[11px] text-ink-3">
                    <th className="py-1 font-normal">Coach</th>
                    <th className="py-1 text-right font-normal">Classes</th>
                    <th className="py-1 text-right font-normal">Pay</th>
                    <th className="py-1 text-right font-normal">Average</th>
                  </tr>
                </thead>
                <tbody>
                  {x.rows.map((r) => (
                    <tr key={r.instructor_id} className="border-t border-line">
                      <td className="py-1.5 pr-2 text-ink">{r.name}</td>
                      <td className="num py-1.5 text-right text-ink-2">{r.paid_classes}</td>
                      <td className="num py-1.5 text-right text-ink">{m(r.total_cents)}</td>
                      <td className="num py-1.5 text-right text-ink-2">{r.average_cents == null ? "" : m(r.average_cents)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </details>
        ))}
        <p className="mt-2 text-[11px] leading-4 text-ink-3">
          Classes are the ones that were paid, holding fees included. Bonuses are in the pay and not in the average.
        </p>
      </Block>
    </div>
  );
}

function Card({ label, value, projected, children }: { label: string; value: string; projected?: boolean; children: React.ReactNode }) {
  return (
    <div className={`panel p-4 ${projected ? "border-dashed" : ""}`}>
      <p className="text-[12px] leading-4 text-ink-2">{label}</p>
      <p className="kpi-figure mt-1.5">{value}</p>
      <p className="mt-1.5 text-[12px] leading-[17px] text-ink-2">{children}</p>
    </div>
  );
}

const PLOT = 180;

function Chart({ o }: { o: PayOverview }) {
  const { bars, legend, max } = chartBars(o.months, o.rows);
  const m = (cents: number) => money(cents, o.currency);
  if (max <= 0) return <p className="text-[13px] text-ink-2">No coach pay in the last 6 months.</p>;
  return (
    <>
      <div className="grid grid-cols-6 gap-2 border-b border-line-2" role="list">
        {bars.map((b) => (
          <div key={b.month} role="listitem" tabIndex={0}
            aria-label={`${monthName(b.month)}: ${m(b.total)}${b.parts.length ? `. ${b.parts.map((p) => `${p.name} ${m(p.cents)}`).join(", ")}` : ""}`}
            className="group relative flex flex-col items-center justify-end outline-offset-2" style={{ height: PLOT + 24 }}>
            {/* On a phone the column is too narrow for the currency as well. */}
            <span className="num mb-1 text-[11px] leading-4 text-ink">
              <span className="sm:hidden">{Math.round(b.total / 100).toLocaleString("en-GB")}</span>
              <span className="hidden sm:inline">{m(b.total)}</span>
            </span>
            <div className="flex w-full max-w-[44px] flex-col-reverse gap-[2px] overflow-hidden rounded-t">
              {b.parts.filter((p) => p.cents > 0).map((p) => (
                <div key={p.id} style={{ background: p.colour, height: Math.max(2, (p.cents / max) * PLOT - 2) }} />
              ))}
            </div>
            {b.parts.length > 0 && (
              <div className="pointer-events-none absolute top-0 z-10 hidden w-44 rounded-lg border border-line-2 bg-surface p-2.5 shadow-md group-hover:block group-focus:block group-first:left-0 group-last:right-0">
                <p className="mb-1 text-[11px] font-medium leading-4 text-ink">{monthName(b.month)}</p>
                {[...b.parts].reverse().map((p) => (
                  <p key={p.id} className="flex items-center gap-1.5 text-[11px] leading-[17px] text-ink-2">
                    <span className="h-2 w-2 shrink-0 rounded-sm" style={{ background: p.colour }} />
                    <span className="min-w-0 flex-1 truncate">{p.name}</span>
                    <span className="num text-ink">{m(p.cents)}</span>
                  </p>
                ))}
              </div>
            )}
          </div>
        ))}
      </div>
      <div className="mt-1 grid grid-cols-6 gap-2 text-center text-[11px] leading-4 text-ink-3" aria-hidden="true">
        {bars.map((b, i) => <span key={b.month}>{monthName(b.month, true)}{i === bars.length - 1 ? " so far" : ""}</span>)}
      </div>
      <ul className="mt-3 flex flex-wrap gap-x-4 gap-y-1">
        {legend.map((c) => (
          <li key={c.id} className="flex items-center gap-1.5 text-[12px] leading-4 text-ink-2">
            <span className="h-2.5 w-2.5 rounded-sm" style={{ background: c.colour }} />{c.name}
          </li>
        ))}
      </ul>
    </>
  );
}

function Breakdown({ months, m }: { months: OverviewMonth[]; m: (c: number) => string }) {
  const cols: [string, keyof OverviewMonth][] = [
    ["Classes that ran", "ran_cents"], ["Core holding fees", "holding_cents"],
    ["Private sessions", "private_cents"], ["Other", "other_cents"], ["Total", "total_cents"],
  ];
  return (
    <div className="overflow-x-auto">
      <table className="w-full min-w-[520px] text-[13px]">
        <thead>
          <tr className="text-[11px] text-ink-3">
            <th className="py-1 text-left font-normal">Month</th>
            {cols.map(([label]) => <th key={label} className="py-1 pl-3 text-right font-normal">{label}</th>)}
          </tr>
        </thead>
        <tbody>
          {[...months].reverse().map((x) => (
            <tr key={x.month} className="border-t border-line">
              <td className="whitespace-nowrap py-1.5 text-ink">{monthName(x.month)}</td>
              {cols.map(([label, key]) => (
                <td key={label} className={`num py-1.5 pl-3 text-right ${key === "total_cents" ? "font-semibold text-ink" : "text-ink-2"}`}>{m(x[key] as number)}</td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
