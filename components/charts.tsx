import { colX, gapShapes, linePieces, shownLabels, ticks, ticksBetween, trend, valY } from "@/lib/charts";

/**
 * Decision 148: the studio's own small chart set, grown from the Decision 146
 * stacked bars. Plain elements and SVG, no chart library and no script: the
 * figures show on hover, on keyboard focus and on tap, and every chart carries
 * the same numbers as a table.
 */
export type ChartKey = { id: string; name: string; colour: string };
export type ChartBar = {
  key: string; label: string; title: string; total: number; parts: (ChartKey & { value: number })[];
  /** Still running: drawn lighter. */ light?: boolean;
  /** A holiday week: shaded and named. */ shade?: string | null;
};
type Fmt = (v: number) => string;
const PLOT = 180;

export function Legend({ items, line }: { items: ChartKey[]; line?: boolean }) {
  return (
    <ul className="mt-3 flex flex-wrap gap-x-4 gap-y-1">
      {items.map((c) => (
        <li key={c.id} className="flex items-center gap-1.5 text-[12px] leading-4 text-ink-2">
          <span className={line ? "h-[3px] w-4 rounded-full" : "h-2.5 w-2.5 rounded-sm"} style={{ background: c.colour }} />{c.name}
        </li>
      ))}
    </ul>
  );
}

function Tip({ i, n, title, rows, below }: { i: number; n: number; title: string; rows: { id: string; name: string; colour?: string; text: string }[]; below?: string | null }) {
  return (
    <div className={`pointer-events-none absolute top-0 z-10 hidden w-44 rounded-lg border border-line-2 bg-surface p-2.5 text-left shadow-md group-hover:block group-focus:block ${i < n / 2 ? "left-0" : "right-0"}`}>
      <p className="mb-1 text-[11px] font-medium leading-4 text-ink">{title}</p>
      {rows.map((p) => (
        <p key={p.id} className="flex items-center gap-1.5 text-[11px] leading-[17px] text-ink-2">
          <span className="h-2 w-2 shrink-0 rounded-sm" style={{ background: p.colour ?? "transparent" }} />
          <span className="min-w-0 flex-1 truncate">{p.name}</span>
          <span className="num text-ink">{p.text}</span>
        </p>
      ))}
      {below && <p className="mt-1 text-[11px] leading-4 text-ink-2">{below}</p>}
    </div>
  );
}

/** Stacked bars. One series is a stack of one, and then needs no legend. */
export function StackedBars({ bars, legend, format, short }: { bars: ChartBar[]; legend?: ChartKey[]; format: Fmt; short?: Fmt }) {
  const max = Math.max(0, ...bars.map((b) => b.total));
  const n = bars.length;
  const grid = { gridTemplateColumns: `repeat(${n}, minmax(0, 1fr))` };
  const labels = shownLabels(n, 7);
  const gap = n > 12 ? "gap-[2px]" : "gap-2";
  return (
    <>
      <div className={`grid ${gap} border-b border-line-2`} style={grid} role="list">
        {bars.map((b, i) => (
          <div key={b.key} role="listitem" tabIndex={0}
            aria-label={`${b.title}: ${format(b.total)}${b.parts.length ? `. ${b.parts.map((p) => `${p.name} ${format(p.value)}`).join(", ")}` : ""}`}
            className="group relative flex flex-col items-center justify-end outline-offset-2"
            style={{ height: PLOT + 24, background: b.shade ? "var(--line)" : undefined }}>
            {/* On a phone the column is too narrow for the currency as well. */}
            {n <= 8 && (
              <span className="num mb-1 text-[11px] leading-4 text-ink">
                <span className="sm:hidden">{(short ?? format)(b.total)}</span>
                <span className="hidden sm:inline">{format(b.total)}</span>
              </span>
            )}
            <div className={`flex w-full max-w-[44px] flex-col-reverse gap-[2px] overflow-hidden rounded-t ${b.light ? "opacity-50" : ""}`}>
              {b.parts.filter((p) => p.value > 0).map((p) => (
                <div key={p.id} style={{ background: p.colour, height: Math.max(2, (p.value / (max || 1)) * PLOT - 2) }} />
              ))}
            </div>
            {b.parts.length > 0 && (
              <Tip i={i} n={n} title={b.title} rows={[...b.parts].reverse().map((p) => ({ ...p, text: format(p.value) }))} />
            )}
          </div>
        ))}
      </div>
      <div className={`mt-1 grid ${gap} text-center text-[11px] leading-4 text-ink-3`} style={grid} aria-hidden="true">
        {bars.map((b, i) => <span key={b.key} className={n > 8 ? "overflow-visible whitespace-nowrap" : ""}>{labels[i] ? b.label : ""}{n <= 8 && b.light ? " so far" : ""}</span>)}
      </div>
      {legend && legend.length > 1 && <Legend items={legend} />}
    </>
  );
}

export type LinePoint = { key: string; label: string; title: string; light?: boolean; shade?: string | null; below?: string | null };

/**
 * Lines over the weeks, on one scale from 0. With `gap`, the space between the
 * first two lines is shaded: green while the first is above, coral while below.
 */
export function Lines({ points, series, format, axis, gap }: {
  points: LinePoint[]; series: (ChartKey & { values: number[] })[]; format: Fmt; axis: Fmt; gap?: { up: string; down: string };
}) {
  const n = points.length;
  const grid = ticks(Math.max(0, ...series.flatMap((s) => s.values)));
  const top = grid[grid.length - 1];
  const running = points[n - 1]?.light ?? false;
  const last = running ? n - 2 : n - 1;
  const pts = (p: [number, number][]) => p.map((q) => q.join(",")).join(" ");
  const shapes = gap ? gapShapes(series[0].values, series[1].values, top) : [];
  const labels = shownLabels(n, 6);
  return (
    <>
      <div className="flex">
        <div className="relative w-11 shrink-0" style={{ height: PLOT }} aria-hidden="true">
          {grid.map((t) => (
            <span key={t} className="num absolute right-1.5 -translate-y-1/2 text-[11px] leading-4 text-ink-3" style={{ top: `${valY(t, top)}%` }}>{axis(t)}</span>
          ))}
        </div>
        <div className="relative min-w-0 flex-1" style={{ height: PLOT }}>
          {points.map((p, i) => p.shade && (
            <div key={p.key} className="absolute inset-y-0" style={{ left: `${(i * 100) / n}%`, width: `${100 / n}%`, background: "var(--line)" }} />
          ))}
          <svg viewBox="0 0 100 100" preserveAspectRatio="none" className="absolute inset-0 h-full w-full overflow-visible" aria-hidden="true">
            {grid.map((t) => <line key={t} x1="0" x2="100" y1={valY(t, top)} y2={valY(t, top)} stroke="var(--line-2)" strokeWidth="1" vectorEffect="non-scaling-stroke" />)}
            {shapes.map((s, i) => <polygon key={i} points={pts(s.points)} fill={s.up ? "#bef738" : "#ff6b45"} fillOpacity={s.at >= last ? 0.14 : 0.28} />)}
            {series.map((s) => (
              <g key={s.id} fill="none" stroke={s.colour} strokeWidth="2" strokeLinejoin="round" strokeLinecap="round">
                {linePieces(s.values, top, 0, last).map((p, i) => <polyline key={i} points={pts(p)} vectorEffect="non-scaling-stroke" />)}
                {running && last >= 0 && <polyline points={pts(linePieces(s.values, top, last, n - 1)[0])} vectorEffect="non-scaling-stroke" strokeDasharray="3 4" opacity="0.6" />}
              </g>
            ))}
          </svg>
          <div className="absolute inset-0 grid" style={{ gridTemplateColumns: `repeat(${n}, minmax(0, 1fr))` }} role="list">
            {points.map((p, i) => (
              <div key={p.key} role="listitem" tabIndex={0} className="group relative outline-offset-[-2px]"
                aria-label={`${p.title}: ${series.map((s) => `${s.name} ${format(s.values[i])}`).join(", ")}${p.below ? `. ${p.below}` : ""}`}>
                <span className="absolute inset-y-0 left-1/2 hidden w-px bg-ink-3 group-hover:block group-focus:block" />
                {series.map((s) => (
                  <span key={s.id} className={`absolute left-1/2 h-2 w-2 -translate-x-1/2 -translate-y-1/2 rounded-full ring-2 ring-surface ${n > 14 ? "hidden group-hover:block group-focus:block" : ""} ${p.light ? "opacity-60" : ""}`}
                        style={{ top: `${valY(s.values[i], top)}%`, background: s.colour }} />
                ))}
                <Tip i={i} n={n} title={p.title} rows={series.map((s) => ({ id: s.id, name: s.name, colour: s.colour, text: format(s.values[i]) }))} below={p.below} />
              </div>
            ))}
          </div>
        </div>
      </div>
      <div className="relative ml-11 mt-1.5 h-8 text-[11px] leading-4 text-ink-3" aria-hidden="true">
        {points.map((p, i) => labels[i] && (
          <span key={p.key} className="absolute -translate-x-1/2 whitespace-nowrap text-center" style={{ left: `${colX(i, n)}%` }}>
            {p.label}{p.light && n <= 8 && <><br />so far</>}
          </span>
        ))}
      </div>
      <Legend items={series} line />
      {gap && (
        <ul className="mt-1.5 flex flex-wrap gap-x-4 gap-y-1">
          {[["#bef738", gap.up], ["#ff6b45", gap.down]].map(([c, t]) => (
            <li key={t} className="flex items-center gap-1.5 text-[12px] leading-4 text-ink-2"><span className="h-2.5 w-4 rounded-sm" style={{ background: c, opacity: 0.45 }} />{t}</li>
          ))}
        </ul>
      )}
    </>
  );
}

/**
 * Decision 149 (6): one line that stays where it is, and a shaded range that
 * opens from it. The first point is today, where both are the same. The scale
 * may go below 0, and 0 is drawn darker.
 */
export function RangeLine({ points, titles, base, range, format, axis }: {
  points: string[]; titles: string[]; base: { name: string; value: number }; range: { name: string; low: number; high: number } | null; format: Fmt; axis: Fmt;
}) {
  const n = points.length, b = base.value;
  const grid = ticksBetween(Math.min(b, range?.low ?? b), Math.max(b, range?.high ?? b));
  const lo = grid[0], span = grid[grid.length - 1] - lo;
  const y = (v: number) => valY(v - lo, span);
  const at = (v: number) => points.map((_, i) => [colX(i, n), y(i === 0 ? b : v)]);
  const pts = (p: number[][]) => p.map((q) => q.join(",")).join(" ");
  const sign = (v: number) => (v < 0 ? `−${format(-v)}` : format(v));
  return (
    <>
      <div className="flex">
        <div className="relative w-14 shrink-0" style={{ height: PLOT }} aria-hidden="true">
          {grid.map((t) => <span key={t} className="num absolute right-1.5 -translate-y-1/2 text-[11px] leading-4 text-ink-3" style={{ top: `${y(t)}%` }}>{axis(t)}</span>)}
        </div>
        <div className="relative min-w-0 flex-1" style={{ height: PLOT }}>
          <svg viewBox="0 0 100 100" preserveAspectRatio="none" className="absolute inset-0 h-full w-full overflow-visible" aria-hidden="true">
            {grid.map((t) => <line key={t} x1="0" x2="100" y1={y(t)} y2={y(t)} stroke={t === 0 ? "var(--ink-3)" : "var(--line-2)"} strokeWidth="1" vectorEffect="non-scaling-stroke" />)}
            {range && <polygon points={pts([...at(range.high), ...at(range.low).reverse()])} fill="#257de0" fillOpacity="0.28" />}
            {range && [range.low, range.high].map((v, i) => <polyline key={i} points={pts(at(v))} fill="none" stroke="#257de0" strokeWidth="1.5" vectorEffect="non-scaling-stroke" />)}
            <polyline points={pts(at(b))} fill="none" stroke="var(--ink-2)" strokeWidth="2" strokeDasharray="5 4" vectorEffect="non-scaling-stroke" />
          </svg>
          <div className="absolute inset-0 grid" style={{ gridTemplateColumns: `repeat(${n}, minmax(0, 1fr))` }} role="list">
            {points.map((p, i) => {
              const rows = [{ id: "base", name: base.name, colour: "var(--ink-2)", text: sign(b) },
                ...(range && i > 0 ? [{ id: "high", name: "With the actions, high", colour: "#257de0", text: sign(range.high) }, { id: "low", name: "With the actions, low", colour: "#257de0", text: sign(range.low) }] : [])];
              return (
                <div key={p} role="listitem" tabIndex={0} className="group relative outline-offset-[-2px]" aria-label={`${titles[i]}, estimate: ${rows.map((r) => `${r.name} ${r.text}`).join(", ")}`}>
                  <span className="absolute inset-y-0 left-1/2 hidden w-px bg-ink-3 group-hover:block group-focus:block" />
                  <Tip i={i} n={n} title={`${titles[i]}, estimate`} rows={rows} />
                </div>
              );
            })}
          </div>
        </div>
      </div>
      <div className="relative ml-14 mt-1.5 h-5 text-[11px] leading-4 text-ink-3" aria-hidden="true">
        {points.map((p, i) => <span key={p} className="absolute -translate-x-1/2 whitespace-nowrap" style={{ left: `${colX(i, n)}%` }}>{p}</span>)}
      </div>
      <Legend line items={[{ id: "base", name: base.name, colour: "var(--ink-2)" }, ...(range ? [{ id: "range", name: range.name, colour: "#257de0" }] : [])]} />
    </>
  );
}

/** The steps people take, as bars of the first step, with the rate between. */
export function FunnelBars({ steps }: { steps: { key: string; label: string; n: number; share: number; from: number | null; rate: number | null }[] }) {
  return (
    <ol className="space-y-2.5">
      {steps.map((s) => (
        <li key={s.key}>
          <p className="mb-1 flex items-baseline justify-between gap-3 text-[13px] leading-[18px]">
            <span className="text-ink">{s.label}</span>
            <span className="text-[12px] text-ink-2">
              {s.from != null && s.from > 0 && <span className="mr-2">{s.rate != null ? `${s.rate}% of the step above` : "too few for a rate"}</span>}
              <span className="num text-[14px] font-semibold text-ink">{s.n.toLocaleString("en-GB")}</span>
            </span>
          </p>
          <div className="h-5 overflow-hidden rounded bg-line"><div className="h-full rounded" style={{ width: `${s.n > 0 ? Math.max(1, s.share) : 0}%`, background: "#257de0" }} /></div>
        </li>
      ))}
    </ol>
  );
}

/** A small line with no scale, beside a figure that already says the number. */
export function Trend({ values, label }: { values: (number | null)[]; label: string }) {
  const p = trend(values);
  if (!p) return null;
  const [x, y] = p[p.length - 1];
  return (
    <div className="relative mt-2 h-7 pr-1" role="img" aria-label={label}>
      <svg viewBox="0 0 100 100" preserveAspectRatio="none" className="h-full w-full overflow-visible">
        <polyline points={p.map((q) => q.join(",")).join(" ")} fill="none" stroke="var(--ink-3)" strokeWidth="1.5" strokeLinejoin="round" vectorEffect="non-scaling-stroke" />
      </svg>
      <span className="absolute h-1.5 w-1.5 -translate-x-1/2 -translate-y-1/2 rounded-full bg-ink" style={{ left: `calc(${x}% - 4px)`, top: `${y}%` }} />
    </div>
  );
}

/** What the chart shows now, and the same numbers as a table. */
export function ChartWords({ children, ai, note, head, rows }: { children: string; /** Decision 149: the week's AI note, when one stands. */ ai?: string | null; note?: string; head: string[]; rows: (string | number)[][] }) {
  return (
    <>
      <p className="mt-3 text-[14px] leading-[21px] text-ink" data-testid="chart-sentence">{ai || children}</p>
      {ai && <p className="mt-0.5 text-[11px] leading-4 text-ink-3">Written by AI on the figures up to last Sunday.</p>}
      {note && <p className="mt-1 text-[12px] leading-[17px] text-ink-2">{note}</p>}
      {rows.length > 0 && (
        <details className="mt-2">
          <summary className="cursor-pointer text-[12px] leading-4 text-lime-text">The numbers</summary>
          <div className="mt-2 overflow-x-auto">
            <table className="w-full text-[12px]">
              <thead><tr className="text-[11px] text-ink-3">{head.map((h, i) => <th key={h} className={`whitespace-nowrap py-1 font-normal ${i ? "pl-3 text-right" : "text-left"}`}>{h}</th>)}</tr></thead>
              <tbody>
                {rows.map((r, k) => (
                  <tr key={k} className="border-t border-line">
                    {r.map((c, i) => <td key={i} className={`whitespace-nowrap py-1 ${i ? "num pl-3 text-right text-ink" : "text-ink-2"}`}>{c}</td>)}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </details>
      )}
    </>
  );
}
