import { instructorScreen, studioToday } from "@/lib/instructor";
import InstructorShell from "@/components/instructor/shell";
import { ApplyForShift, WithdrawApplication, DirectedCover } from "../actions-ui";
import ClaimCalendar, { type MonthBlock, type Terms } from "@/components/instructor/claim-calendar";
import ClassTag from "@/components/instructor/class-tag";
import { monthClosedSentence } from "@/lib/coach-month";

export const dynamic = "force-dynamic";

type Directed = {
  request_id: string; occurrence_id: string; name: string; when_label: string;
  room_name: string | null; booked_count: number; capacity: number;
  asked_by_name: string; tier: string | null; flex_deadline_short: string | null;
};

/**
 * Decision 58: cover a colleague asked YOU to take, at the top of Open classes.
 * "{Name} asked you to cover …" with Confirm I'll cover / Can't.
 */
function DirectedCovers({ items }: { items: Directed[] }) {
  if (items.length === 0) return null;
  return (
    <section className="mb-5">
      <div className="m-card px-4 py-3.5" style={{ boxShadow: "0 0 0 1.5px var(--lime-text)" }}>
        <p className="text-[15px] font-semibold leading-[22px] text-ink">Asked to cover</p>
        <p className="m-sub mt-0.5 text-ink-3">
          A colleague asked you in particular. Confirm and the studio arranges it.
        </p>
        <ul className="mt-3 space-y-2">
          {items.map((c) => (
            <li key={c.request_id} className="rounded-xl border border-line px-3 py-2.5">
              <p className="text-[14px] leading-5 text-ink">
                <span className="font-semibold">{c.asked_by_name}</span> asked you to cover {c.name}
              </p>
              <p className="m-sub mt-0.5 text-ink-3">
                {c.when_label}{c.room_name ? ` · ${c.room_name}` : ""} · <span className="num">{c.booked_count}/{c.capacity}</span> booked
              </p>
              <DirectedCover occurrenceId={c.occurrence_id} requestId={c.request_id} />
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

type Horizon = {
  horizon_days: number; core_cap: number;
  standing: { core: number; flex: number };
  months: MonthBlock[];
};

/**
 * SHIFTS — two models, decided by the studio's `claiming_enabled` switch.
 *
 * ASSIGNED (off): Decision 17 open shifts — apply, staff approve. The list is
 * every open class, no eligibility filter.
 *
 * CLAIMING (on, migration 149): the studio publishes UNASSIGNED classes and the
 * instructor CLAIMS them across the whole occurrence horizon — further ahead
 * than members book (members are held to booking_window_days; there is no
 * publication reveal, because month_published is true when publication is off).
 * One section per month: the classes they can take, or — for a month they have
 * not sent availability for — "send it in and these open up", never a blank list.
 * Core claims are capped per week (soft: "ask anyway"); flex is unlimited.
 */
export default async function ShiftsPage() {
  const { ctx, supabase } = await instructorScreen();
  const { data: claimingOn } = await supabase.rpc("claiming_enabled", { p_studio_id: ctx.studio_id });

  // Decision 58: cover directed to this instructor, shown in both models.
  const { data: ocData } = await supabase.rpc("instructor_open_classes", { p_instructor_id: ctx.instructor_id });
  const directed = ((ocData as { directed_covers?: Directed[] } | null)?.directed_covers) ?? [];
  // Decision 139 (b): months opened early that this coach is not yet let into.
  const closedMonths = ((ocData as { closed_months?: string[] } | null)?.closed_months) ?? [];
  const closedNote = closedMonths.length > 0 ? (
    <div className="m-card mb-5 px-4 py-3">
      {closedMonths.map((m) => (
        <p key={m} className="text-[14px] leading-5 text-ink-2">{monthClosedSentence(m)}</p>
      ))}
    </div>
  ) : null;

  // ---- CLAIMING MODEL -------------------------------------------------------
  if (claimingOn) {
    const [{ data }, { data: t }] = await Promise.all([
      supabase.rpc("instructor_claim_horizon", { p_instructor_id: ctx.instructor_id }),
      supabase.rpc("claim_guarantee_terms", { p_instructor_id: ctx.instructor_id }),
    ]);
    const hz = data as unknown as Horizon | null;
    const months = hz?.months ?? [];
    const mineCount = months.reduce((n, m) => n + m.classes.filter((c) => c.mine).length, 0);

    return (
      <InstructorShell ctx={ctx} title="Open classes" badges={{ "/instructor/shifts": mineCount + directed.length }}>
        <DirectedCovers items={directed} />
        {closedNote}
        <ClaimCalendar
          months={months}
          coreCap={hz?.core_cap ?? 0}
          standingCore={hz?.standing.core ?? 0}
          standingFlex={hz?.standing.flex ?? 0}
          terms={t as unknown as Terms}
          currency={ctx.currency}
          today={studioToday(ctx.timezone)}
          studioName={ctx.studio_name}
          timeFormat={ctx.time_format}
        />
      </InstructorShell>
    );
  }

  // ---- ASSIGNED MODEL (Decision 17 open classes) ----------------------------
  // instructor_open_classes was already fetched above (ocData) for directed
  // covers; reuse it for the open-shift list rather than asking twice.
  const openData = ocData;
  const pendingData = await supabase.rpc("instructor_pending_claims", { p_instructor_id: ctx.instructor_id });

  type Open = {
    occurrence_id: string; name: string; local_date: string; local_start: string;
    when_label: string; room_name: string | null; booked_count: number; capacity: number;
    tier: string | null; flex_deadline_short: string | null;
  };
  type Pending = {
    occurrence_id: string; name: string; local_date: string;
    local_start: string; local_end: string; room_name: string | null;
    capacity: number; booked_count: number;
  };
  const open = ((openData as { classes?: Open[] } | null)?.classes) ?? [];
  const pending = (pendingData.data ?? []) as unknown as Pending[];
  const pendingIds = new Set(pending.map((p) => p.occurrence_id));
  const pendingWhen = (p: Pending) =>
    new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", weekday: "short", day: "numeric", month: "short" })
      .format(new Date(`${p.local_date}T00:00:00Z`)) + `, ${p.local_start}`;
  const openList = open.filter((o) => !pendingIds.has(o.occurrence_id));

  return (
    <InstructorShell ctx={ctx} title="Open classes" badges={{ "/instructor/shifts": pending.length + directed.length }}>
      <DirectedCovers items={directed} />
      {closedNote}
      {pending.length > 0 && (
        <section className="mb-5">
          <h2 className="m-sub mb-2 text-ink-3">Waiting on the studio</h2>
          <ul className="space-y-2">
            {pending.map((p) => (
              <li key={p.occurrence_id} className="m-card px-3 py-3"
                  style={{ boxShadow: "inset 0 0 0 1.5px var(--accent-chip)" }}>
                <div className="flex items-baseline gap-3">
                  <span className="min-w-0 flex-1">
                    <span className="block truncate text-[15px] leading-5 text-ink">{p.name}</span>
                    <span className="m-sub block text-ink-3">
                      {pendingWhen(p)}{p.room_name ? ` · ${p.room_name}` : ""}
                    </span>
                  </span>
                  <span className="shrink-0 rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
                        style={{ background: "var(--accent-chip)", color: "var(--lime-text)" }}>Pending</span>
                </div>
                <p className="mt-1.5 text-[12px] leading-[17px] text-ink-2">
                  You&apos;ve asked for this class. The studio will confirm. You can pull out until they do.
                </p>
                <WithdrawApplication occurrenceId={p.occurrence_id} />
              </li>
            ))}
          </ul>
        </section>
      )}

      <h2 className="m-sub mb-2 text-ink-3">Open classes</h2>
      {openList.length === 0 ? (
        <div className="m-card px-4 py-6">
          <p className="text-[15px] leading-6 text-ink">No open classes right now.</p>
          <p className="m-sub mt-1 text-ink-2">
            When the studio has a class with nobody down to teach it, it appears
            here and you can take it.
          </p>
        </div>
      ) : (
        <ul className="space-y-2">
          {openList.map((o) => (
            <li key={o.occurrence_id} className="m-card px-3 py-3"
                style={ctx.guaranteesEnabled && (o.tier === "core" || o.tier === "always")
                  ? { background: "var(--accent-chip)" } : undefined}>
              <div className="flex items-baseline gap-3">
                <span className="min-w-0 flex-1">
                  <span className="flex items-center gap-2">
                    <span className="min-w-0 truncate text-[15px] leading-5 text-ink">{o.name}</span>
                    <ClassTag tier={o.tier} flexDeadlineShort={o.flex_deadline_short}
                      guaranteesEnabled={ctx.guaranteesEnabled} flexEnabled={ctx.flexEnabled} />
                  </span>
                  <span className="m-sub block text-ink-3">
                    {o.when_label}{o.room_name ? ` · ${o.room_name}` : ""}
                  </span>
                </span>
                <span className="num shrink-0 text-[13px] leading-5 text-ink-2">
                  {o.booked_count}/{o.capacity}
                </span>
              </div>
              <ApplyForShift occurrenceId={o.occurrence_id} name={o.name} when={o.when_label} studioName={ctx.studio_name} />
            </li>
          ))}
        </ul>
      )}
      <p className="m-sub mt-5 text-ink-3">
        Staff approve every one of these. Taking a class does not book you in, and
        approving somebody withdraws the rest for that class.
      </p>
    </InstructorShell>
  );
}
