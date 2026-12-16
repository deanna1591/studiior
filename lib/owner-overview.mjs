// Decision 148: the words of the two overviews. Every figure is worked out in
// SQL (owner_overview, class_overview); this only names dates, shortens money
// and says what a chart shows now. Pure, node-tested.
import { planDate, planSlot, typeWords } from "./class-plan.mjs";
import { DOW_LONG } from "./demand.mjs";
import { COACH_COLOURS, OTHER_COLOUR, monthName } from "./pay-overview.mjs";

/** Fewer people than this is a count, never a rate (point 11). */
export const MIN_FOR_RATE = 10;
/** The earlier month must hold this many open days before a change shows (point 5). */
export const MIN_OPEN_DAYS = 14;

const n0 = (n) => Number(n).toLocaleString("en-GB");
const count = (n, one, many = `${one}s`) => `${n0(n)} ${n === 1 ? one : many}`;
const LONG = new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "long", timeZone: "UTC" });
/** "2026-12-07" as "7 December". */
export const dayName = (d) => (d ? LONG.format(new Date(`${d}T00:00:00Z`)) : "");
export const addDays = (d, k) => new Date(Date.parse(`${d}T00:00:00Z`) + k * 864e5).toISOString().slice(0, 10);

/** "₱12.5k" for an axis. */
export function shortMoney(cents, money) {
  const v = cents / 100;
  if (Math.abs(v) < 1000) return money(cents);
  return `${money(0).replace("0", "")}${(v / 1000).toLocaleString("en-GB", { maximumFractionDigits: 1 })}k`;
}

/** The small words on a week: launch, holidays, or still running. */
export function weekNote(w) {
  if (w.running) return "so far";
  if (w.launch) return "launch week";
  if (w.holiday) return "holiday week";
  return null;
}

/** The weeks a sentence may speak about: finished, and not a holiday week. */
export const spokenWeeks = (weeks) => (weeks ?? []).filter((w) => !w.running && !w.holiday);
const lastTwo = (weeks) => { const s = spokenWeeks(weeks); return [s[s.length - 1] ?? null, s[s.length - 2] ?? null]; };
const before = (w) => (w.launch ? "launch week" : `the week of ${dayName(w.week)}`);

/** Whether last month can be compared with, and the line that says why not. */
export function comparison(o) {
  const ok = o.before.open_days >= MIN_OPEN_DAYS;
  const span = `${Number(o.before.from.slice(8))} to ${planDate(o.before.to)}`;
  return { ok, span, why: ok ? null
    : `Changes from last month are not shown yet: the studio was open only ${count(o.before.open_days, "day")} from ${span}, and a fair comparison needs ${MIN_OPEN_DAYS}.` };
}

const rate = (n, of) => (of >= MIN_FOR_RATE ? Math.round((100 * n) / of) : null);

function moneyChange(now, was, money) {
  const d = now - was;
  if (d === 0) return "the same as";
  const pct = was > 0 ? ` (${d > 0 ? "+" : "−"}${Math.abs(Math.round((100 * d) / was))}%)` : "";
  return `${money(Math.abs(d))} ${d > 0 ? "more" : "less"}${pct} than`;
}
const peopleChange = (now, was) => (now === was ? "the same as" : `${n0(Math.abs(now - was))} ${now > was ? "more" : "fewer"} than`);
const rateChange = (now, was) => (now === was ? "the same as" : `${Math.abs(now - was)} points ${now > was ? "higher" : "lower"} than`);

/** The eight cards: a name, a figure, a line under it, the change, the trend. */
export function cards(o, money) {
  const a = o.now, b = o.before, cmp = comparison(o);
  const weeks = (o.weeks ?? []).filter((w) => !w.running);
  const net = a.income_cents - a.pay_cents, netBefore = b.income_cents - b.pay_cents;
  const left = a.received_cents - a.pay_cents;
  const span = a.from === a.to ? planDate(a.to) : `${Number(a.from.slice(8))} to ${planDate(a.to)}`;
  const change = (words) => (cmp.ok ? `${words} ${cmp.span}` : null);
  const bought = rate(a.paid_n, a.paid_of), boughtWas = rate(b.paid_n, b.paid_of);
  const young = o.today < o.stay_from;
  const stay = rate(a.stay_n, a.stay_of), stayWas = rate(b.stay_n, b.stay_of);
  const few = "too few for a rate";
  return [
    { key: "income", label: "Class income", value: money(a.income_cents), sub: `Value of the seats used, ${span}`,
      change: change(moneyChange(a.income_cents, b.income_cents, money)), trend: weeks.map((w) => w.income_cents) },
    { key: "pay", label: "Coach pay", value: money(a.pay_cents), sub: `For ${span}, holding fees and bonuses included`,
      change: change(moneyChange(a.pay_cents, b.pay_cents, money)), trend: weeks.map((w) => w.pay_cents) },
    { key: "net", label: net < 0 ? "Loss" : "Profit", value: money(Math.abs(net)), tone: net < 0 ? "loss" : "profit", sub: `Class income less coach pay.${net < 0 ? " The line rises as the loss gets smaller." : ""}`,
      change: cmp.ok ? (net === netBefore ? `the same as ${cmp.span}` : `${money(Math.abs(net - netBefore))} ${net > netBefore ? "better" : "worse"} than ${cmp.span}`) : null,
      trend: weeks.map((w) => w.income_cents - w.pay_cents) },
    { key: "received", label: "Money received", value: money(a.received_cents),
      sub: `Plans, packs, classes and reservation fees paid ${span}. After coach pay, ${money(Math.abs(left))} ${left < 0 ? "short" : "left"}.`,
      change: change(moneyChange(a.received_cents, b.received_cents, money)), trend: weeks.map((w) => w.received_cents) },
    { key: "paying", label: "Active paying members", value: n0(a.paying),
      sub: a.paying === 0 ? "Nobody holds a paid plan or pack today" : a.intro > 0 ? `With a plan or pack today, ${n0(a.intro)} on an intro offer` : "With a plan or pack today",
      change: change(peopleChange(a.paying, b.paying)), trend: weeks.map((w) => w.paying) },
    { key: "signups", label: "New sign-ups", value: n0(a.signups), sub: `Joined ${span}`,
      change: change(peopleChange(a.signups, b.signups)), trend: weeks.map((w) => w.signups) },
    { key: "bought", label: "First class to paid", value: bought != null ? `${bought}%` : n0(a.paid_n),
      sub: `${n0(a.paid_n)} of ${n0(a.paid_of)} bought within 4 weeks of a first class${bought == null ? `, ${few}` : ""}`,
      change: bought != null && boughtWas != null ? change(rateChange(bought, boughtWas)) : null,
      trend: weeks.map((w) => (w.paid_of >= MIN_FOR_RATE ? (100 * w.paid_n) / w.paid_of : null)) },
    young
      ? { key: "stay", label: "Still coming after 4 weeks", value: "Too early", sub: `From ${dayName(o.stay_from)}, 8 weeks after opening`, change: null, trend: [] }
      : { key: "stay", label: "Still coming after 4 weeks", value: stay != null ? `${stay}%` : n0(a.stay_n),
          sub: `${n0(a.stay_n)} of ${n0(a.stay_of)} came again in weeks 5 to 8${stay == null ? `, ${few}` : ""}`,
          change: stay != null && stayWas != null ? change(rateChange(stay, stayWas)) : null,
          trend: weeks.map((w) => (w.stay_of >= MIN_FOR_RATE ? (100 * w.stay_n) / w.stay_of : null)) },
  ];
}

/** Under the weekly line. */
export function weeklySentence(weeks, money) {
  const [w, p] = lastTwo(weeks);
  if (!w) return "The first full week has not ended yet.";
  const net = w.income_cents - w.pay_cents;
  const out = [`In ${w.launch ? "launch week" : `the week of ${dayName(w.week)}`}, classes earned ${money(w.income_cents)} against ${money(w.pay_cents)} of coach pay, ${
    net === 0 ? "breaking even" : `a ${net < 0 ? "loss" : "profit"} of ${money(Math.abs(net))}`}.`];
  if (p) {
    const was = p.income_cents - p.pay_cents;
    out.push(net === was ? `That is the same as ${before(p)}.` : `That is ${money(Math.abs(net - was))} ${net > was ? "better" : "worse"} than ${before(p)}.`);
  }
  return out.join(" ");
}

/** The funnel's steps, with the rate from the step above. */
export function funnelSteps(f) {
  const steps = [["signed", "Signed up"], ["booked", "Booked"], ["came", "Came"], ["bought", "Bought"], ["again", "Bought again"]];
  return steps.map(([key, label], i) => {
    const prev = i ? f[steps[i - 1][0]] : null;
    return { key, label, n: f[key], share: f.signed > 0 ? (100 * f[key]) / f.signed : 0, from: prev,
             rate: prev == null ? null : rate(f[key], prev) };
  });
}

export function funnelSentence(f) {
  if (!f || f.signed === 0) return "Nobody has signed up in the last 90 days.";
  const s = funnelSteps(f);
  const out = [`Of ${count(f.signed, "person", "people")} who signed up in the last 90 days, ${n0(f.booked)} booked, ${n0(f.came)} came and ${n0(f.bought)} bought.`];
  const rated = s.filter((x) => x.rate != null);
  const low = rated.reduce((m, x) => (m == null || x.rate < m.rate ? x : m), null);
  if (low && low.rate < 100) {
    const at = s.findIndex((x) => x.key === low.key);
    out.push(`The biggest drop is from ${s[at - 1].label.toLowerCase()} to ${low.label.toLowerCase()}, ${low.rate}%.`);
  }
  if (f.bought_not_came > 0) out.push(`${count(f.bought_not_came, "more person has", "more people have")} bought and not come yet.`);
  out.push("People who joined lately have had less time, so the later steps are always lower.");
  return out.join(" ");
}

/** Under members over time. */
export function membersSentence(weeks) {
  const [w, p] = lastTwo(weeks);
  if (!w) return "The first full week has not ended yet.";
  const end = dayName(addDays(w.week, 6));
  const out = [`In the 4 weeks to ${end}, ${count(w.active, "person", "people")} came${p && p.active !== w.active ? `, ${n0(Math.abs(w.active - p.active))} ${w.active > p.active ? "more" : "fewer"} than a week before` : ""}.`];
  out.push(`${count(w.new, "person", "people")} took a first class that week, and ${n0(w.lapsed)} had stopped coming with no plan.`);
  return out.join(" ");
}

/** "Founding Unlimited (Limited to the first 20...)" as "Founding Unlimited". */
export const planShort = (name) => String(name ?? "").replace(/\s*\(.*$/, "").trim() || "Plan";

/**
 * The plans drawn in the monthly bars. Eight colours, by the plan's own key, so
 * a plan keeps its colour; the rest are drawn together.
 */
export function planBars(months, rows) {
  const by = new Map();
  for (const r of rows ?? []) {
    const c = by.get(r.key) ?? { id: r.key, name: planShort(r.name), total: 0 };
    c.total += r.cents; by.set(r.key, c);
  }
  const top = [...by.values()].filter((c) => c.total > 0).sort((a, b) => b.total - a.total || (a.id < b.id ? -1 : 1));
  const shown = top.slice(0, COACH_COLOURS.length).sort((a, b) => (a.id < b.id ? -1 : 1)).map((c, i) => ({ id: c.id, name: c.name, colour: COACH_COLOURS[i] }));
  const ids = new Set(shown.map((c) => c.id));
  const rest = { id: "other", name: "Other plans", colour: OTHER_COLOUR };
  const bars = (months ?? []).map((m) => {
    const mine = (rows ?? []).filter((r) => r.month === m.month);
    const parts = shown.map((c) => ({ ...c, value: mine.find((r) => r.key === c.id)?.cents ?? 0 })).filter((p) => p.value > 0);
    const other = mine.filter((r) => !ids.has(r.key)).reduce((s, r) => s + r.cents, 0);
    if (other > 0) parts.push({ ...rest, value: other });
    return { key: m.month, total: m.total_cents, parts };
  });
  return { bars, legend: top.length > shown.length ? [...shown, rest] : shown };
}

export function plansSentence(months, rows, money) {
  const m = months?.[months.length - 1];
  if (!m || (months ?? []).every((x) => x.total_cents === 0)) return "No money has been received yet.";
  const mine = (rows ?? []).filter((r) => r.month === m.month).sort((a, b) => b.cents - a.cents);
  const name = monthName(m.month).split(" ")[0];
  const out = [m.total_cents === 0 ? `Nothing has been received in ${name} so far.`
    : `${money(m.total_cents)} received in ${name} so far, most of it from ${mine[0].key === "reservation" ? "reservation fees" : planShort(mine[0].name)} (${money(mine[0].cents)}).`];
  const p = months[months.length - 2];
  if (p) out.push(`All of ${monthName(p.month).split(" ")[0]} brought ${money(p.total_cents)}.`);
  return out.join(" ");
}

// --- Demand: the class overview -------------------------------------------------

export function heatSentence(o) {
  const hours = o.hours ?? [];
  if (hours.length === 0) return "No full week of classes to look at yet.";
  const n = (l) => hours.filter((h) => h.label === l).length;
  const span = `${dayName(o.from)} to ${dayName(o.to)}`;
  const bits = [];
  if (n("earning")) bits.push(`${n("earning")} earned`);
  if (n("even")) bits.push(`${n("even")} broke even`);
  if (n("losing")) bits.push(`${n("losing")} lost money`);
  const some = bits.length ? bits.join(", ").replace(/, ([^,]*)$/, " and $1") : "none earned or lost money";
  const out = [`From ${span}, of ${count(hours.length, "hour")} on the timetable, ${some}.`];
  if (n("idle")) out.push(`${n("idle")} cost nothing and earned nothing, because no class ran.`);
  if (n("early")) out.push(`${n("early")} ${n("early") === 1 ? "has" : "have"} too few weeks to say.`);
  return out.join(" ");
}

/** What a square says when it is tapped. */
export function hourFacts(h, money) {
  const net = h.income_cents - h.pay_cents;
  const out = [`${h.ran} of ${h.sched} ran`];
  if (h.capacity > 0) out.push(`${h.booked} of ${h.capacity} places booked (${Math.round((100 * h.booked) / h.capacity)}%)`);
  out.push(h.costed === 0 ? "no income and no coach pay"
    : `${money(h.income_cents)} in class income, ${money(h.pay_cents)} in coach pay, ${net === 0 ? "breaking even" : `a ${net < 0 ? "loss" : "profit"} of ${money(Math.abs(net))}`}`);
  return out;
}

export function slotsSentence(o, money, format = "12h") {
  const b = o.best?.[0], w = o.worst?.[0];
  if (!b && !w) return "No class has earned or cost anything in these weeks yet.";
  const name = (s) => `${DOW_LONG[s.dow]} ${planSlot({ ...s, type_name: "" }, format).split(" ").slice(1).join(" ")} ${typeWords(s.type_name)}`;
  const out = [];
  if (b) out.push(`${name(b)} earned the most, ${money(b.net_cents)} after coach pay.`);
  else out.push("No slot earned more than its coach pay.");
  if (w) out.push(`${name(w)} lost the most, ${money(-w.net_cents)}.`);
  return out.join(" ");
}

export function bookingsSentence(weeks) {
  const [w, p] = lastTwo(weeks);
  if (!w) return "The first full week has not ended yet.";
  const d = p ? w.booked - p.booked : 0;
  return `${count(w.booked, "booking")} in ${w.launch ? "launch week" : `the week of ${dayName(w.week)}`}${
    p ? (d === 0 ? `, the same as ${before(p)}` : `, ${n0(Math.abs(d))} ${d > 0 ? "more" : "fewer"} than ${before(p)}`) : ""}.`;
}

export function ranSentence(weeks) {
  const [w, p] = lastTwo(weeks);
  if (!w) return "The first full week has not ended yet.";
  const out = [`${n0(w.ran)} of ${count(w.sched, "class", "classes")} ran in ${w.launch ? "launch week" : `the week of ${dayName(w.week)}`}; ${n0(w.cancelled)} ${w.cancelled === 1 ? "was" : "were"} cancelled because too few people booked.`];
  if (p) out.push(`${p.launch ? "Launch week" : `The week of ${dayName(p.week)}`} ran ${n0(p.ran)} of ${n0(p.sched)}.`);
  return out.join(" ");
}
