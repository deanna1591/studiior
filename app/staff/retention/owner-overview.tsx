import Link from "next/link";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/database.types";
import { Block, BlockEmpty, BlockError } from "@/components/dashboard/block";
import { ChartWords, FunnelBars, Lines, StackedBars, Trend } from "@/components/charts";
import { money } from "@/lib/dashboard";
import { planDate } from "@/lib/class-plan";
import { monthName } from "@/lib/pay-overview";
import {
  cards, comparison, dayName, funnelSentence, funnelSteps, membersSentence, planBars, planShort, plansSentence, shortMoney, weekNote, weeklySentence,
  type OwnerOverview,
} from "@/lib/owner-overview";
import ShowCharts from "./show-charts";

/**
 * Decision 148: the studio at a glance, at the top of Retention. Owners and
 * managers only; owner_overview refuses everyone else. One read, made after the
 * page itself so the member list never waits for it.
 */
const INCOME = "#257de0", PAY = "#f47230", NEW = "#6a4ce2";

export function OverviewWait({ title }: { title: string }) {
  return (
    <section className="mb-6" aria-busy="true">
      <h2 className="s-head mb-3">{title}</h2>
      <div className="panel p-4 text-[13px] text-ink-2">Working out the numbers…</div>
    </section>
  );
}

export default async function OwnerOverviewSection({ supabase, studioId, all }: { supabase: SupabaseClient<Database>; studioId: string; all: boolean }) {
  const [{ data, error }, { data: noteData }] = await Promise.all([
    supabase.rpc("owner_overview", { p_studio_id: studioId, p_all: all }),
    // Decision 149: the week's notes. Without one, the written sentence stands.
    supabase.rpc("owner_chart_notes_list", { p_studio_id: studioId }),
  ]);
  const notes = (noteData ?? {}) as Record<string, string | undefined>;
  const o = data as unknown as OwnerOverview | null;
  if (error || !o) {
    return <section className="mb-6"><h2 className="s-head mb-3">Studio overview</h2><BlockError what="studio overview" message={error?.message ?? "no answer"} /></section>;
  }
  if (o.state === "empty") {
    return (
      <section className="mb-6" data-testid="owner-overview">
        <h2 className="s-head mb-3">Studio overview</h2>
        <BlockEmpty>Class income, coach pay, profit and how members come back all show here once the studio has opened and the first class has been taken.</BlockEmpty>
      </section>
    );
  }
  const m = (c: number) => money(c, o.currency);
  const n = (v: number) => v.toLocaleString("en-GB");
  const cmp = comparison(o);
  const points = o.weeks.map((w) => {
    const net = w.income_cents - w.pay_cents, note = weekNote(w);
    return { key: w.week, label: planDate(w.week), title: `Week of ${dayName(w.week)}${note ? `, ${note}` : ""}`, light: w.running, shade: w.holiday ? "holiday week" : null,
             below: `${net < 0 ? "Loss" : "Profit"} ${m(Math.abs(net))}` };
  });
  const people = points.map((p) => ({ ...p, below: null }));
  const name = (i: number) => `${planDate(o.weeks[i].week)}${weekNote(o.weeks[i]) ? `, ${weekNote(o.weeks[i])}` : ""}`;
  const plans = planBars(o.months, o.plans);
  const holiday = o.weeks.some((w) => w.holiday) ? " Shaded weeks hold Christmas or New Year and are left out of the sentences." : "";
  const noMoney = o.weeks.every((w) => w.income_cents === 0 && w.pay_cents === 0);
  const noPeople = o.weeks.every((w) => w.active === 0 && w.new === 0 && w.lapsed === 0);

  return (
    <section className="mb-8" data-testid="owner-overview">
      <h2 className="s-head">Studio overview</h2>
      <p className="mb-3 mt-1 text-[12px] leading-[17px] text-ink-2">
        {monthName(o.now.from)} so far.{cmp.why ? ` ${cmp.why}` : ""}
      </p>
      <dl className="grid grid-cols-2 gap-2 lg:grid-cols-4">
        {cards(o, m).map((c) => (
          <div key={c.key} className="panel flex flex-col p-3" data-testid={`overview-${c.key}`}>
            <dt className="text-[12px] leading-4 text-ink-2">{c.label}</dt>
            <dd className="kpi-figure kpi-figure-sm mt-1" style={c.tone === "loss" ? { color: "var(--coral)" } : undefined}>{c.value}</dd>
            <dd className="mt-1 text-[12px] leading-4 text-ink-2">{c.sub}</dd>
            {c.change && <dd className="mt-1 text-[12px] leading-4 text-ink">{c.change}</dd>}
            <dd className="mt-auto"><Trend values={c.trend} label={`${c.label} week by week`} /></dd>
          </div>
        ))}
      </dl>

      <ShowCharts>
        <div className="grid grid-cols-1 gap-3 xl:grid-cols-2">
          <Block title="Class income against coach pay, by week">
            {noMoney ? <BlockEmpty>Fills in once a class has run: what its seats were worth, against what the coach was paid.</BlockEmpty> : (
              <>
                <Lines points={points} format={m} axis={(v) => shortMoney(v, m)} gap={{ up: "Profit", down: "Loss" }}
                  series={[{ id: "income", name: "Class income", colour: INCOME, values: o.weeks.map((w) => w.income_cents) },
                           { id: "pay", name: "Coach pay", colour: PAY, values: o.weeks.map((w) => w.pay_cents) }]} />
                <ChartWords ai={notes.money} head={["Week of", "Class income", "Coach pay", "Profit or loss"]}
                  note={`Class income is the value of the seats used that week, free seats as nothing.${holiday}`}
                  rows={o.weeks.map((w, i) => { const net = w.income_cents - w.pay_cents; return [name(i), m(w.income_cents), m(w.pay_cents), `${net < 0 ? "−" : ""}${m(Math.abs(net))}`]; })}>
                  {weeklySentence(o.weeks, m)}
                </ChartWords>
              </>
            )}
          </Block>
          <Block title="From sign-up to buying again">
            {o.funnel.signed === 0 ? <BlockEmpty>Fills in as people sign up, book, come and buy.</BlockEmpty> : (
              <>
                <FunnelBars steps={funnelSteps(o.funnel)} />
                <ChartWords ai={notes.funnel} head={["Step", "People", "Of the step above"]} note="Creators, staff and test accounts are left out. A gift card or a reservation fee is not a purchase."
                  rows={funnelSteps(o.funnel).map((s) => [s.label, n(s.n), s.from == null ? "" : s.rate != null ? `${s.rate}%` : "too few"])}>
                  {funnelSentence(o.funnel)}
                </ChartWords>
              </>
            )}
          </Block>
          <Block title="Members over time, by week">
            {noPeople ? <BlockEmpty>Fills in once people have come to class: new, still coming, and stopped.</BlockEmpty> : (
              <>
                <Lines points={people} format={n} axis={n}
                  series={[{ id: "active", name: "Active: came in the last 4 weeks", colour: INCOME, values: o.weeks.map((w) => w.active) },
                           { id: "lapsed", name: "Lapsed: came before, no plan", colour: PAY, values: o.weeks.map((w) => w.lapsed) },
                           { id: "new", name: "New: first class that week", colour: NEW, values: o.weeks.map((w) => w.new) }]} />
                <ChartWords ai={notes.members} head={["Week of", "Active", "Lapsed", "New"]} note={o.more ? undefined : "Nobody can lapse in the first 4 weeks after opening, so that line starts late."}
                  rows={o.weeks.map((w, i) => [name(i), n(w.active), n(w.lapsed), n(w.new)])}>
                  {membersSentence(o.weeks)}
                </ChartWords>
              </>
            )}
          </Block>
          <Block title="Money received by plan, by month">
            {o.plans.length === 0 ? <BlockEmpty>Fills in with the first plan, pack or class somebody buys.</BlockEmpty> : (
              <>
                <StackedBars legend={plans.legend} format={m} short={(v) => Math.round(v / 100).toLocaleString("en-GB")}
                  bars={plans.bars.map((b, i) => ({ ...b, label: monthName(b.key, true), title: `${monthName(b.key)}${i === plans.bars.length - 1 ? " so far" : ""}`, light: i === plans.bars.length - 1 }))} />
                <ChartWords ai={notes.plans} head={["Month", "Plan", "Bought", "Received"]}
                  note="On the day it was paid, before refunds. A pack counts in full here, and in class income above only as its classes are taken."
                  rows={o.plans.map((r) => [monthName(r.month), planShort(r.name), n(r.n), m(r.cents)])}>
                  {plansSentence(o.months, o.plans, m)}
                </ChartWords>
              </>
            )}
          </Block>
        </div>
        {(o.more || o.all) && (
          <p className="mt-3 text-[13px]"><Link href={o.all ? "/retention" : "/retention?history=all"} className="text-lime-text underline-offset-4 hover:underline">{o.all ? "Show the last 26 weeks" : "Show every week since opening"}</Link></p>
        )}
      </ShowCharts>
    </section>
  );
}
