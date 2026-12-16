// Decision 148: the shared chart arithmetic. Pure, so node can test it
// (test/owner-overview.test.mjs). Percentages of the plot, top left is 0 0.

/** Round gridlines from 0 to at least `max`: [0, 5000, 10000]. */
export function ticks(max, want = 3) {
  if (!(max > 0)) return [0];
  const raw = max / want;
  const pow = 10 ** Math.floor(Math.log10(raw));
  const step = Math.max(1, [1, 2, 2.5, 5, 10].map((m) => m * pow).find((s) => s >= raw && Number.isInteger(s)) ?? 10 * pow);
  const out = [];
  for (let v = 0; ; v += step) { out.push(v); if (v >= max) return out; }
}

/** Round gridlines that hold both ends and 0: [-50000, 0]. For a figure that can be a loss. */
export function ticksBetween(min, max) {
  const lo = Math.min(0, min), hi = Math.max(0, max);
  if (lo === hi) return [0];
  const g = ticks(hi - lo), step = g[1];
  const out = [];
  for (let v = Math.floor(lo / step) * step; ; v += step) { out.push(v); if (v >= hi) return out; }
}

/** The middle of column i of n, across the plot. */
export const colX = (i, n) => ((i + 0.5) * 100) / n;
export const valY = (v, top) => 100 - (100 * v) / (top || 1);

/** Points for a polyline; a missing value breaks the line into pieces. */
export function linePieces(values, top, from = 0, to = values.length - 1) {
  const out = []; let cur = [];
  for (let i = from; i <= to; i++) {
    if (values[i] == null) { if (cur.length) out.push(cur); cur = []; continue; }
    cur.push([colX(i, values.length), valY(values[i], top)]);
  }
  if (cur.length) out.push(cur);
  return out;
}

/**
 * The space between two lines, as shapes that are each all profit or all loss.
 * Where the lines cross, the shape is cut at the crossing.
 */
export function gapShapes(a, b, top) {
  const n = a.length, out = [];
  const pt = (i, v) => [colX(i, n), valY(v, top)];
  for (let i = 0; i + 1 < n; i++) {
    const d0 = a[i] - b[i], d1 = a[i + 1] - b[i + 1];
    if (d0 === 0 && d1 === 0) continue;
    if (d0 * d1 >= 0) {
      out.push({ up: d0 + d1 > 0, at: i, points: [pt(i, a[i]), pt(i + 1, a[i + 1]), pt(i + 1, b[i + 1]), pt(i, b[i])] });
    } else {
      const t = d0 / (d0 - d1), x = pt(i + t, a[i] + t * (a[i + 1] - a[i]));
      out.push({ up: d0 > 0, at: i, points: [pt(i, a[i]), x, pt(i, b[i])] });
      out.push({ up: d1 > 0, at: i, points: [x, pt(i + 1, a[i + 1]), pt(i + 1, b[i + 1])] });
    }
  }
  return out;
}

/** Which columns carry a date, so labels never touch: every one up to `fit`. */
export function shownLabels(n, fit = 7) {
  const step = Math.max(1, Math.ceil(n / fit));
  return Array.from({ length: n }, (_, i) => (n - 1 - i) % step === 0);
}

/** A small trend line: the points, or null when there are fewer than two. */
export function trend(values) {
  const v = values.filter((x) => x != null);
  if (v.length < 2) return null;
  const lo = Math.min(0, ...v), hi = Math.max(0, ...v), span = hi - lo || 1;
  return v.map((x, i) => [(i * 100) / (v.length - 1), 100 - (100 * (x - lo)) / span]);
}
