import Link from "next/link";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/database.types";
import { Block, BlockEmpty, BlockError } from "@/components/dashboard/block";
import { ChartWords, StackedBars } from "@/components/charts";
import HeatMap from "@/components/heat-map";
import { money } from "@/lib/dashboard";
import { DOW_LONG, hourLabel } from "@/lib/demand";
import { PLAN_LABEL, planDate, planSlot } from "@/lib/class-plan";
import { bookingsSentence, dayName, heatSentence, ranSentence, slotsSentence, weekNote, type ClassOverview, type OverviewSlot } from "@/lib/owner-overview";

/**
 * Decision 148: which hours earn, at the top of the Demand view. Owners and
 * managers only; class_overview refuses everyone else. Profit is the Decision
 * 147 profit, over the same weeks.
 */
const BLUE = "#257de0", GREY = "#a8a29e";

function Slots({ title, rows, max, colour, sign, m, format }: {
  title: string; rows: OverviewSlot[]; max: number; colour: string; sign: string; m: (c: number) => string; format: "12h" | "24h";
}) {
  if (rows.length === 0) return null;
  return (
    <div>
      <h3 className="mb-1.5 text-[12px] font-medium leading-4 text-ink-2">{title}</h3>
      <ul className="space-y-2">
        {rows.map((s) => (
          <li key={`${s.dow}-${s.hr}-${s.type_name}`}>
            <p className="flex items-baseline justify-between gap-3 text-[13px] leading-[18px] text-ink">
              <span className="min-w-0">{planSlot(s, format)}</span><span className="num shrink-0">{sign}{m(Math.abs(s.net_cents))}</span>
            </p>
            <div className="mt-0.5 h-2 rounded-sm" style={{ width: `${Math.max(1, (100 * Math.abs(s.net_cents)) / max)}%`, background: colour }} />
            <p className="mt-0.5 text-[11px] leading-4 text-ink-2">{s.ran} of {s.sched} ran, {s.seats} {s.seats === 1 ? "seat" : "seats"} used{s.free_seats > 0 ? `, ${s.free_seats} free` : ""}</p>
          </li>
        ))}
      </ul>
    </div>
  );
}

export default async function ClassOverviewSection({ supabase, studioId, timeFormat, all }: {
  supabase: SupabaseClient<Database>; studioId: string; timeFormat: "12h" | "24h"; all: boolean;
}) {
  const [{ data, error }, { data: noteData }] = await Promise.all([
    supabase.rpc("class_overview", { p_studio_id: studioId, p_all: all }),
    // Decision 149: the week's notes. Without one, the written sentence stands.
    supabase.rpc("owner_chart_notes_list", { p_studio_id: studioId }),
  ]);
  const notes = (noteData ?? {}) as Record<string, string | undefined>;
  const o = data as unknown as ClassOverview | null;
  if (error || !o) {
    return <section className="mb-6"><h2 className="s-head mb-3">Class overview</h2><BlockError what="class overview" message={error?.message ?? "no answer"} /></section>;
  }
  if (o.state === "empty") {
    return (
      <section className="mb-6" data-testid="class-overview">
        <h2 className="s-head mb-3">Class overview</h2>
        <BlockEmpty>Which hours earn, how many bookings each week brings and how many classes run all show here once the studio has opened.</BlockEmpty>
      </section>
    );
  }
  const m = (c: number) => money(c, o.currency);
  const n = (v: number) => v.toLocaleString("en-GB");
  const name = (i: number) => `${planDate(o.weeks[i].week)}${weekNote(o.weeks[i]) ? `, ${weekNote(o.weeks[i])}` : ""}`;
  const bar = (i: number) => ({ key: o.weeks[i].week, label: planDate(o.weeks[i].week), title: `Week of ${dayName(o.weeks[i].week)}${weekNote(o.weeks[i]) ? `, ${weekNote(o.weeks[i])}` : ""}`,
                               light: o.weeks[i].running, shade: o.weeks[i].holiday ? "holiday week" : null });
  const holiday = o.weeks.some((w) => w.holiday) ? "Shaded weeks hold Christmas or New Year and are left out of the sentence." : undefined;
  const max = Math.max(1, ...[...o.best, ...o.worst].map((s) => Math.abs(s.net_cents)));
  const span = o.from && o.to ? `, ${planDate(o.from)} to ${planDate(o.to)}` : "";
  const net = (c: number) => `${c < 0 ? "−" : ""}${m(Math.abs(c))}`;
  return (
    <section className="mb-8" data-testid="class-overview">
      <h2 className="s-head mb-3">Class overview</h2>
      <div className="grid grid-cols-1 gap-3 xl:grid-cols-2">
        <Block title={`What each hour made${span}`}>
          {o.hours.length === 0 ? <BlockEmpty>Fills in after the first full week that is not launch week.</BlockEmpty> : (
            <>
              <HeatMap hours={o.hours} currency={o.currency} timeFormat={timeFormat} />
              <ChartWords ai={notes.hours} head={["Hour", "Result", "Ran", "Places booked", "Class income", "Coach pay"]}
                note="Class income is the value of the seats used. Launch week, Christmas and New Year weeks, privates and creator sessions are left out."
                rows={o.hours.map((h) => [`${DOW_LONG[h.dow]} ${hourLabel(h.hr, timeFormat)}`, h.label === "early" ? "Not enough data" : PLAN_LABEL[h.label], `${h.ran} of ${h.sched}`, `${h.booked} of ${h.capacity}`, m(h.income_cents), m(h.pay_cents)])}>
                {heatSentence(o)}
              </ChartWords>
            </>
          )}
        </Block>
        <Block title={`Best and worst slots${span}`}>
          {o.best.length + o.worst.length === 0 ? <BlockEmpty>Fills in once a class has earned or cost something.</BlockEmpty> : (
            <>
              <div className="space-y-4">
                <Slots title="Earned the most after coach pay" rows={o.best} max={max} colour={BLUE} sign="" m={m} format={timeFormat} />
                <Slots title="Lost the most" rows={o.worst} max={max} colour="var(--coral-fill)" sign="−" m={m} format={timeFormat} />
              </div>
              <ChartWords ai={notes.slots} head={["Slot", "Class income", "Coach pay", "Profit or loss"]}
                rows={[...o.best, ...o.worst].map((s) => [planSlot(s, timeFormat), m(s.income_cents), m(s.pay_cents), net(s.net_cents)])}>
                {slotsSentence(o, m, timeFormat)}
              </ChartWords>
            </>
          )}
        </Block>
        <Block title="Bookings, by week">
          {o.weeks.every((w) => w.booked === 0) ? <BlockEmpty>Fills in with the first booking.</BlockEmpty> : (
            <>
              <StackedBars format={n} bars={o.weeks.map((w, i) => ({ ...bar(i), total: w.booked, parts: [{ id: "booked", name: "Bookings", colour: BLUE, value: w.booked }] }))} />
              <ChartWords ai={notes.bookings} head={["Week of", "Bookings"]} note={holiday} rows={o.weeks.map((w, i) => [name(i), n(w.booked)])}>{bookingsSentence(o.weeks)}</ChartWords>
            </>
          )}
        </Block>
        <Block title="Classes that ran and were cancelled, by week">
          {o.weeks.every((w) => w.ran + w.cancelled === 0) ? <BlockEmpty>Fills in once the first class has run.</BlockEmpty> : (
            <>
              <StackedBars format={n} legend={[{ id: "ran", name: "Ran", colour: BLUE }, { id: "cancelled", name: "Cancelled, too few booked", colour: GREY }]}
                bars={o.weeks.map((w, i) => ({ ...bar(i), total: w.ran + w.cancelled,
                  parts: [{ id: "ran", name: "Ran", colour: BLUE, value: w.ran }, { id: "cancelled", name: "Cancelled", colour: GREY, value: w.cancelled }] }))} />
              <ChartWords ai={notes.ran} head={["Week of", "Ran", "Cancelled", "Still to come"]} note={holiday} rows={o.weeks.map((w, i) => [name(i), n(w.ran), n(w.cancelled), n(w.coming)])}>{ranSentence(o.weeks)}</ChartWords>
            </>
          )}
        </Block>
      </div>
      {(o.more || o.all) && (
        <p className="mt-3 text-[13px]"><Link href={`/schedule?layer=demand${o.all ? "" : "&history=all"}`} className="text-lime-text underline-offset-4 hover:underline">{o.all ? "Show the last 26 weeks" : "Show every week since opening"}</Link></p>
      )}
    </section>
  );
}
