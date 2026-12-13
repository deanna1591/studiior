import Link from "next/link";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, Empty, SectionLabel } from "@/components/ui";
import EditLines from "./edit-lines";
import { linesFromWeek, type AvailLine } from "@/lib/availability-edit";
import ReopenControls from "./reopen";
import RemindCoaches from "./remind";
import { REMINDER_SENTENCE, statusDetail, statusLabel } from "@/lib/availability-reminders";

export const dynamic = "force-dynamic";

type CycleRow = {
  instructor_id: string; name: string; has_login: boolean;
  submission_id: string | null; status: string; submitted_at: string | null;
};

// Decision 140 part 4: one row per active coach, from availability_reminder_board.
type BoardCoach = {
  instructor_id: string; name: string; has_login: boolean; state: string;
  state_at: string | null; last_reminded_at: string | null; will_receive: boolean;
};
type Board = {
  period_start: string; month: string; due_on: string; link: string;
  month_open: boolean; template_on: boolean; reminders_running: boolean;
  will_receive: number; coaches: BoardCoach[];
};

/**
 * One place for the month's submissions, and — the point of it — for who has
 * not sent one. Chasing six people by message is the work this removes, so the
 * list of who is missing sits above the list of who is done.
 */
export default async function AvailabilityInbox({
  searchParams,
}: { searchParams: { p?: string } }) {
  const screen = await staffScreen("/availability");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  if (!isManagerUp(ctx.role)) {
    return (
      <AppShell {...shell} title="Availability">
        <Denied what="Reviewing availability" role={ctx.role} />
      </AppShell>
    );
  }

  const [{ data: cycleData }, { data: unconfirmedData }, { data: boardData }] = await Promise.all([
    supabase.rpc("availability_cycle", {
      p_studio_id: ctx.studioId, p_period_start: searchParams.p ?? undefined,
    }),
    supabase.rpc("unconfirmed_summary", { p_studio_id: ctx.studioId }),
    // Decision 140: the per-coach status list, in the same wave.
    supabase.rpc("availability_reminder_board", {
      p_studio_id: ctx.studioId, p_period_start: searchParams.p ?? undefined,
    }),
  ]);
  const board = boardData as unknown as Board | null;

  const cycle = cycleData as unknown as {
    period_start: string; due_on: string; due_day: number; overdue: boolean;
    days_left: number; instructors: CycleRow[];
    awaiting_review: number; not_submitted: number;
  } | null;
  const unconfirmed = unconfirmedData as unknown as {
    line: string | null;
    detail: { instructor_id: string; name: string; classes: number;
              list: { occurrence_id: string; name: string; local: string }[] }[];
  } | null;

  if (!cycle) {
    return <AppShell {...shell} title="Availability"><Empty>Nothing to show.</Empty></AppShell>;
  }

  const fmt = (d: string, opts: Intl.DateTimeFormatOptions) =>
    new Intl.DateTimeFormat("en-GB", { ...opts, timeZone: ctx.timeZone })
      .format(new Date(`${d}T12:00:00Z`));
  const month = fmt(cycle.period_start, { month: "long", year: "numeric" });
  const due = fmt(cycle.due_on, { day: "numeric", month: "long" });
  // An instant (a status date, a reminder) as the studio's short date.
  const stamp = (iso: string) =>
    new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone: ctx.timeZone })
      .format(new Date(iso));

  // Decision 140 part 8: a coach whose weekly pattern reaches the month shows
  // as "On file (weekly pattern)" in the status list, from the database's own
  // rule (instructor_month_covered), so the page no longer looks it up itself.
  const missing = cycle.instructors.filter(
    (i) => i.status !== "submitted" && i.status !== "approved");
  const waiting = cycle.instructors.filter((i) => i.status === "submitted");
  const done = cycle.instructors.filter((i) => i.status === "approved");

  // Decision 18(c)/(d): each card shows the submitted hours inline, weekday
  // lines then date lines, editable in place by a manager or owner.
  const [py, pm] = cycle.period_start.split("-").map(Number);
  const periodEnd = new Date(Date.UTC(py, pm, 0)).toISOString().slice(0, 10);
  const weeks = new Map<string, AvailLine[]>(await Promise.all(
    [...waiting, ...done].map(async (i) => {
      const { data } = await supabase.rpc("availability_submission_week", {
        p_instructor_id: i.instructor_id, p_period_start: cycle.period_start,
      });
      return [i.instructor_id, linesFromWeek(data as never)] as [string, AvailLine[]];
    })));
  const first = (n: string) => (n ?? "").split(" ")[0];

  return (
    <AppShell {...shell} title={`Availability — ${month}`}>
      {/* The confirmation line lives here too. One line, never one per class. */}
      {unconfirmed?.line && (
        <section className="mb-6 border-l-[3px] px-3 py-2.5"
                 style={{ borderLeftColor: "var(--coral)", background: "var(--coral-tint)" }}>
          <p className="text-[13px] leading-[18px] text-ink">{unconfirmed.line}.</p>
          <ul className="mt-1.5 space-y-0.5">
            {(unconfirmed.detail ?? []).map((d) => (
              <li key={d.instructor_id} className="text-[12.5px] leading-[18px] text-ink-2">
                <Link href={`/my/week?i=${d.instructor_id}`}
                      className="underline underline-offset-4">{d.name}</Link>
                {" — "}
                {d.list.map((c) => `${c.name} ${c.local}`).join("; ")}
              </li>
            ))}
          </ul>
          <p className="mt-1.5 text-[12px] leading-4 text-ink-2">
            Nothing has been released. These classes still have their instructor —
            what to do about them is yours to decide.
          </p>
        </section>
      )}

      <p className="mb-5 max-w-[58ch] text-[13px] leading-[20px] text-ink-2">
        Patterns for {month} are due on <strong>{due}</strong>, the{" "}
        {cycle.due_day}
        {cycle.due_day % 10 === 1 && cycle.due_day !== 11 ? "st"
          : cycle.due_day % 10 === 2 && cycle.due_day !== 12 ? "nd"
          : cycle.due_day % 10 === 3 && cycle.due_day !== 13 ? "rd" : "th"}{" "}
        of the month before.{" "}
        {cycle.overdue ? "That date has passed." : `${cycle.days_left} days to go.`}
        {/* Decision 140 part 12: said only while reminders are running. */}
        {board?.reminders_running ? ` ${REMINDER_SENTENCE}` : ""}
      </p>

      {board && (
        <RemindCoaches period={board.period_start} month={board.month}
          count={board.will_receive} link={board.link}
          canRemind={board.month_open && board.template_on} />
      )}

      {board && board.coaches.length > 0 && (
        <section className="mb-8" data-testid="coach-status-list">
          <SectionLabel>Coaches: {board.coaches.length}</SectionLabel>
          <ul className="mt-2 divide-y divide-line rounded-xl border border-line bg-surface">
            {board.coaches.map((c) => (
              <li key={c.instructor_id}
                  className="flex flex-wrap items-baseline justify-between gap-x-4 px-3.5 py-2.5">
                <span className="text-[14px] leading-5 text-ink">{c.name}</span>
                <span className="text-[12px] leading-4 text-ink-3">
                  <span className="text-ink-2">{statusLabel(c.state)}</span>
                  {statusDetail(c, stamp) ? ` · ${statusDetail(c, stamp)}` : ""}
                </span>
              </li>
            ))}
          </ul>
        </section>
      )}

      {missing.length > 0 && (
        <p className="mb-8 max-w-[58ch] text-[12px] leading-[18px] text-ink-3">
          You can type somebody&rsquo;s pattern in for them from their
          instructor page — entering it yourself counts as approving it.
        </p>
      )}

      <section className="mb-8">
        <SectionLabel>Waiting for you — {waiting.length}</SectionLabel>
        {waiting.length === 0 ? (
          <p className="mt-2 text-[13px] leading-[20px] text-ink-3">Nothing to review.</p>
        ) : (
          <ul className="mt-2 divide-y divide-line rounded-xl border border-line bg-surface">
            {waiting.map((i) => (
              <li key={i.instructor_id} className="px-3.5 py-3">
                <div className="flex flex-wrap items-baseline justify-between gap-x-4">
                  <Link href={`/instructors/${i.instructor_id}/availability`}
                        className="text-[14px] leading-5 text-lime-text underline underline-offset-4">
                    {i.name}
                  </Link>
                  <span className="text-[12px] leading-4 text-ink-3">
                    Sent {i.submitted_at ? fmt(i.submitted_at.slice(0, 10),
                      { day: "numeric", month: "short" }) : ""}
                  </span>
                </div>
                {i.submission_id && (
                  <EditLines submissionId={i.submission_id} initial={weeks.get(i.instructor_id) ?? []}
                    periodStart={cycle.period_start} periodEnd={periodEnd}
                    firstName={first(i.name)} approved={false} />
                )}
              </li>
            ))}
          </ul>
        )}
      </section>

      {done.length > 0 && (
        <section>
          <SectionLabel>Approved — {done.length}</SectionLabel>
          <ul className="mt-2 divide-y divide-line rounded-xl border border-line bg-surface">
            {done.map((i) => (
              <li key={i.instructor_id} className="px-3.5 py-2.5">
                <span className="text-[14px] leading-5 text-ink-2">{i.name}</span>
                {i.submission_id && (
                  <EditLines submissionId={i.submission_id} initial={weeks.get(i.instructor_id) ?? []}
                    periodStart={cycle.period_start} periodEnd={periodEnd}
                    firstName={first(i.name)} approved />
                )}
                {/* Decision 96: reopen an approved month so the instructor can
                    edit it — but only before the cut-off. After the due day the
                    button is gone (the function refuses too, as a belt). */}
                {i.submission_id && !cycle.overdue && (
                  <ReopenControls submissionId={i.submission_id} />
                )}
              </li>
            ))}
          </ul>
          {cycle.overdue && (
            <p className="mt-2 max-w-[58ch] text-[12px] leading-[18px] text-ink-3">
              The cut-off for {month} has passed, so these can no longer be reopened.
              Ask the instructor to send a change request instead.
            </p>
          )}
        </section>
      )}
    </AppShell>
  );
}
