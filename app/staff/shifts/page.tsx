import { AppShell, Empty, NavLink, Rows, SectionLabel } from "@/components/ui";
import { staffScreen } from "@/lib/screen";
import { fmtTime, fmtDayLong } from "@/lib/time";
import { ApplyForm } from "./form";
import { RequestCoverForm, WithdrawCoverForm } from "./cover/form";
import { coachesPending, hideClosedMonths, monthClosedSentence, monthNameOf } from "@/lib/coach-month";

export const dynamic = "force-dynamic";

/**
 * The instructor's screen: shifts nobody is teaching yet.
 *
 * Decision 17 in one page. They ask; staff decide. Their stated availability is
 * shown as context beside each shift and never used to hide one — Decision 9's
 * rule that a hard block gets worked around by not using the feature applies
 * just as much to applying as it does to being assigned.
 *
 * Decision 18 changes the bottom half. "I can't make it" used to release the
 * class on the spot; it now asks for cover, and the copy is explicit that they
 * are still teaching it until somebody answers. An instructor who walks away
 * believing they are off a class they are still on is the failure this whole
 * decision exists to prevent.
 */
export default async function Shifts() {
  const screen = await staffScreen("/shifts");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  const { data: me } = await supabase.rpc("auth_instructor_id", { target: ctx.studioId });
  if (!me) {
    return (
      <AppShell {...shell} title="Open shifts">
        <Empty>
          This is the instructors&rsquo; screen. You are signed in as{" "}
          {ctx.role.replace("_", " ")}.{" "}
          <NavLink href="/shifts/applications">See who has applied</NavLink>
        </Empty>
      </AppShell>
    );
  }

  const [{ data: openAll }, { data: mine }, { data: teaching }, { data: covers }, { data: pubs }] = await Promise.all([
    supabase.from("class_occurrences")
      .select("id, name, starts_at, ends_at, capacity, booked_count, staffing, rooms(name)")
      .in("staffing", ["open", "pending_approval"])
      .eq("status", "scheduled")
      .gt("starts_at", new Date().toISOString())
      .order("starts_at").order("id").limit(40),
    supabase.from("shift_applications")
      .select("id, occurrence_id, status").eq("instructor_id", me).eq("status", "pending"),
    supabase.from("class_occurrences")
      .select("id, name, starts_at, booked_count, rooms(name)")
      .eq("instructor_id", me).eq("status", "scheduled")
      .gt("starts_at", new Date().toISOString())
      .order("starts_at").order("id").limit(20),
    supabase.from("cover_requests")
      .select("id, occurrence_id").eq("instructor_id", me).eq("status", "pending"),
    // Decision 139 (b) part 9: the same rule as the coach app. apply_for_shift
    // is the boundary; this keeps a closed month's classes off the list.
    supabase.from("schedule_publications")
      .select("month, opened_early, coaches_told_at")
      .eq("studio_id", ctx.studioId).eq("opened_early", true).is("coaches_told_at", null),
  ]);

  const applied = new Set((mine ?? []).map((a) => a.occurrence_id));
  const closedKeys = (pubs ?? []).filter(coachesPending).map((p) => p.month);
  const open = hideClosedMonths(openAll ?? [], closedKeys, applied, ctx.timeZone);
  const thisMonth = new Date().toISOString().slice(0, 8) + "01";
  const closedNames = closedKeys.filter((k) => k >= thisMonth).sort().map(monthNameOf);
  // Decision 18: a class they are teaching and have already asked to be let off
  // shows what they asked, not another way to ask.
  const asked = new Map((covers ?? []).map((c) => [c.occurrence_id, c.id]));

  // Availability is context, not a filter. Asked per shift so the answer is the
  // same one the studio will see on the application.
  const availability = new Map<string, boolean>();
  await Promise.all((open ?? []).map(async (o) => {
    const { data } = await supabase.rpc("instructor_available_at", {
      p_instructor_id: me, p_starts_at: o.starts_at, p_ends_at: o.ends_at,
    });
    availability.set(o.id, data !== false);
  }));

  const when = (iso: string) =>
    `${fmtDayLong(iso, ctx.timeZone)}, ${fmtTime(iso, ctx.timeZone, ctx.timeFormat)}`;

  return (
    <AppShell {...shell} title="Open shifts">
      <SectionLabel>Nobody is teaching these yet</SectionLabel>
      {closedNames.map((m) => (
        <p key={m} className="mb-3 text-[13px] leading-5 text-ink-2">{monthClosedSentence(m)}</p>
      ))}
      {(open ?? []).length === 0 ? (
        <Empty>No open shifts right now. The studio will publish them here.</Empty>
      ) : (
        <Rows>
          {(open ?? []).map((o) => {
            const free = availability.get(o.id) ?? true;
            const already = applied.has(o.id);
            return (
              <div key={o.id} className="flex items-start justify-between gap-4 px-3 py-3">
                <span className="min-w-0">
                  <span className="block truncate text-[14px] leading-5 text-ink">{o.name}</span>
                  <span className="block text-[12px] leading-4 text-ink-3">
                    {when(o.starts_at)}
                    {o.rooms?.name ? ` · ${o.rooms.name}` : ""}
                    {" · "}<span className="num">{o.booked_count}</span> booked
                  </span>
                  {!free && (
                    <span className="mt-0.5 block text-[12px] leading-4"
                          style={{ color: "var(--amber-deep)" }}>
                      Outside the availability you gave us — you can still ask.
                    </span>
                  )}
                </span>
                {already ? (
                  <span className="shrink-0 text-[12px] leading-4 text-ink-3">Asked for</span>
                ) : (
                  <ApplyForm occurrenceId={o.id} outside={!free} />
                )}
              </div>
            );
          })}
        </Rows>
      )}

      <div className="mt-8">
        <SectionLabel>You are teaching</SectionLabel>
        {(teaching ?? []).length === 0 ? (
          <Empty>Nothing coming up.</Empty>
        ) : (
          <Rows>
            {(teaching ?? []).map((o) => (
              <div key={o.id} className="flex items-start justify-between gap-4 px-3 py-3">
                <span className="min-w-0">
                  <span className="block truncate text-[14px] leading-5 text-ink">{o.name}</span>
                  <span className="block text-[12px] leading-4 text-ink-3">
                    {when(o.starts_at)}
                    {o.rooms?.name ? ` · ${o.rooms.name}` : ""}
                    {" · "}<span className="num">{o.booked_count}</span> booked
                  </span>
                  {asked.has(o.id) && (
                    <span className="mt-0.5 block text-[12px] leading-4"
                          style={{ color: "var(--amber-deep)" }}>
                      You have asked for cover. Until the studio answers, this is
                      still yours.
                    </span>
                  )}
                </span>
                {asked.get(o.id)
                  ? <WithdrawCoverForm requestId={asked.get(o.id)!} />
                  : <RequestCoverForm occurrenceId={o.id} />}
              </div>
            ))}
          </Rows>
        )}
      </div>
    </AppShell>
  );
}
