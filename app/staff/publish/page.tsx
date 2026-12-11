import Link from "next/link";
import { isManagerUp } from "@/lib/auth";
import { fmtTime } from "@/lib/time";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, Notice, SectionLabel } from "@/components/ui";
import PublishForm from "./publish-form";
import ClearMonthButton from "./clear-month";
import { confirmRosterFor, carryForwardNow, resendMonthRoster } from "./actions";
import { OPEN_EARLY_STATE } from "@/lib/open-early";
import { buttonQuietClass } from "@/components/ui";

export const dynamic = "force-dynamic";

type Facts = {
  month: string; label: string; enabled: boolean;
  is_current: boolean; is_past: boolean;
  published: boolean; published_at: string | null; auto: boolean;
  opened_early?: boolean; coaches_told_at?: string | null; coaches_pending?: boolean;
  classes: number; open_shifts: number; bookings: number;
  booking_members: number; booking_classes: number;
  instructors: {
    instructor_id: string; name: string; classes: number; reachable: boolean;
    notified_at: string | null; confirmed_at: string | null; cover_pending: number;
  }[];
};

/** What one instructor's row says about the roster, once the month is out. */
function rosterState(i: Facts["instructors"][number]) {
  if (i.confirmed_at) {
    return i.cover_pending > 0
      ? `confirmed · ${i.cover_pending} flagged for cover`
      : "confirmed";
  }
  if (i.cover_pending > 0) return `${i.cover_pending} flagged for cover · not confirmed`;
  if (i.notified_at) return "sent · not confirmed";
  if (!i.reachable) return "not sent";
  return "not sent";
}

/**
 * Decision 25: the month is the unit, so the screen is a list of months.
 *
 * This month and the next three, each read through publish_month_preview() —
 * the same facts publish_month() records, so what a manager read before
 * pressing is what the row says afterwards. Everything the brief says a studio
 * must see before publishing is in the selected month's card: how many
 * classes, how many still unstaffed, which instructors and how many each.
 *
 * Publishing with holes is allowed and warned, never blocked. An open shift is
 * a real state and Decision 17 handles it.
 */
export default async function PublishPage({ searchParams }: { searchParams: { m?: string; just?: string; err?: string; carried?: string; cleared_n?: string; tpl?: string; resent?: string } }) {
  const screen = await staffScreen("/publish");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  if (!isManagerUp(ctx.role)) {
    return (
      <AppShell {...shell} title="Publish">
        <Denied what="Publishing the timetable" role={ctx.role} />
      </AppShell>
    );
  }

  if (!ctx.publicationEnabled) {
    return (
      <AppShell {...shell} title="Publish">
        <p className="max-w-[60ch] text-[13px] leading-[19px] text-ink-2">
          Your timetable is live as soon as it is made — every month is visible and bookable
          the moment its classes exist. If you would rather build a month as a draft and
          publish it when it is ready, turn that on under{" "}
          <Link href="/settings" className="underline underline-offset-4">Settings</Link>.
        </p>
      </AppShell>
    );
  }

  // The studio's months, from its own clock. The first of this month in the
  // studio's zone, as a date key, then +1..+3 months by wall arithmetic.
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: ctx.timeZone, year: "numeric", month: "numeric",
  }).formatToParts(new Date());
  const y = Number(parts.find((p) => p.type === "year")?.value);
  const m0 = Number(parts.find((p) => p.type === "month")?.value);
  const monthKey = (offset: number) => {
    const d = new Date(Date.UTC(y, m0 - 1 + offset, 1));
    return d.toISOString().slice(0, 10);
  };
  const months = [0, 1, 2, 3].map(monthKey);

  const previews = await Promise.all(
    months.map((mk) => supabase.rpc("publish_month_preview", { p_studio_id: ctx.studioId, p_month: mk })),
  );
  const facts = previews.map((p) => p.data as unknown as Facts | null);
  const failed = previews.find((p) => p.error)?.error ?? null;

  // Decision 59: with confirmations off there is no "confirm the month" to
  // track — the roster email just states the schedule and the cover rule.
  const { data: cfg } = await supabase.from("studio_settings")
    .select("assignment_confirmations").eq("studio_id", ctx.studioId).maybeSingle();
  const confirmationsOn = cfg?.assignment_confirmations ?? false;

  // The selected month: ?m=YYYY-MM, else the first draft, else this month.
  const wanted = searchParams.m ? `${searchParams.m}-01` : null;
  const selected =
    facts.find((f) => f && f.month === wanted) ??
    facts.find((f) => f && !f.published) ??
    facts[0];

  // G: carry-forward. The preview is empty (enabled:false) for a studio with
  // the switch off, and lists the silent-past-deadline instructors otherwise —
  // what would carry, and what would not with why. Only meaningful once the
  // month is published (that is when instructors are notified).
  type CarryPreview = {
    enabled: boolean;
    instructors: { instructor_id: string; instructor_name: string; carry_count: number;
      report: { label: string; reason: string; carried: boolean }[] }[];
  };
  let carry: CarryPreview | null = null;
  if (selected?.published) {
    const { data: cp } = await supabase.rpc("roster_carry_preview", { p_studio_id: ctx.studioId, p_month: selected.month });
    carry = cp as unknown as CarryPreview | null;
  }

  const when = (iso: string) =>
    new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "short", timeZone: ctx.timeZone })
      .format(new Date(iso)) + " " + fmtTime(iso, ctx.timeZone, ctx.timeFormat);

  return (
    <AppShell {...shell} title="Publish">
      <p className="mb-6 max-w-[64ch] text-[13px] leading-[19px] text-ink-2">
        A month is a draft until you publish it. Members see and book only published months;
        instructors are sent their own classes to confirm when you publish. Fill the month
        first, then publish it here.
      </p>

      {failed && (
        <div className="mb-4 max-w-[60ch] border-l-[3px] bg-coral-tint px-3 py-2 text-[13px] leading-[19px] text-ink"
             style={{ borderLeftColor: "var(--coral)" }} role="alert">
          The months could not be read — this is not an empty timetable.
          <span className="num block text-[12px] text-ink-2">{failed.message}</span>
        </div>
      )}

      {searchParams.err && <Notice kind="error">{searchParams.err}</Notice>}
      {searchParams.resent && <Notice kind="ok">{searchParams.resent}</Notice>}
      {searchParams.carried === "1" && <Notice kind="ok">Rosters carried forward. Anything not carried is listed below with why.</Notice>}
      {searchParams.cleared_n && (
        <Notice kind="ok">
          Cleared {searchParams.cleared_n} {searchParams.cleared_n === "1" ? "class" : "classes"} — every one is now an open shift.
          {searchParams.tpl && Number(searchParams.tpl) > 0 && ` ${searchParams.tpl} recurring ${Number(searchParams.tpl) === 1 ? "class" : "classes"} cleared too, so future months start unassigned.`}
        </Notice>
      )}

      {/* Rendered from the facts, not from a message the action carried back:
          the row says who was sent a roster and who could not be. */}
      {searchParams.just === "1" && selected?.published && (
        <Notice kind="ok">
          {selected.label} is published: {selected.classes} classes,{" "}
          {selected.coaches_pending
            ? "open for booking now. No instructor has been emailed yet."
            : `${selected.instructors.filter((i) => i.notified_at).length} sent their roster.`}
          {selected.open_shifts > 0 && (
            <> {selected.open_shifts} {selected.open_shifts === 1 ? "class has" : "classes have"} nobody
            teaching yet — {selected.open_shifts === 1 ? "it is an open shift" : "they are open shifts"} now.</>
          )}
          {selected.instructors.some((i) => !i.reachable) && (
            <span className="block">
              No login, so nothing was emailed — tell them yourself:{" "}
              {selected.instructors.filter((i) => !i.reachable).map((i) => `${i.name} (${i.classes})`).join(", ")}.
            </span>
          )}
        </Notice>
      )}

      <div className="grid gap-8 md:grid-cols-[minmax(0,18rem)_minmax(0,1fr)]">
        <section>
          <SectionLabel>Months</SectionLabel>
          <ul className="mt-3 divide-y divide-line rounded border border-line bg-surface">
            {facts.map((f) => f && (
              <li key={f.month}>
                <Link href={`/publish?m=${f.month.slice(0, 7)}`}
                      className={`block px-3.5 py-3 hover:bg-paper ${selected?.month === f.month ? "bg-paper" : ""}`}
                      aria-current={selected?.month === f.month ? "page" : undefined}>
                  <span className="flex items-baseline justify-between gap-3">
                    <span className="text-[13px] font-medium leading-[18px] text-ink">{f.label}</span>
                    <span className="text-[12px] leading-4 text-ink-2">
                      {f.published ? "Published" : f.classes === 0 ? "Nothing yet" : "Draft"}
                    </span>
                  </span>
                  <span className="num mt-0.5 block text-[12px] leading-4 text-ink-3">
                    {f.classes} {f.classes === 1 ? "class" : "classes"}
                    {f.open_shifts > 0 && ` · ${f.open_shifts} unstaffed`}
                  </span>
                </Link>
              </li>
            ))}
          </ul>
        </section>

        {selected && (
          <section>
            <SectionLabel>{selected.label}</SectionLabel>

            <div className="mt-3 grid grid-cols-3 gap-x-6 gap-y-4">
              <div>
                <div className="num text-[20px] leading-7 text-ink">{selected.classes}</div>
                <div className="text-[12px] leading-4 text-ink-2">classes</div>
              </div>
              <div>
                <div className="num text-[20px] leading-7 text-ink">{selected.open_shifts}</div>
                <div className="text-[12px] leading-4 text-ink-2">with nobody teaching</div>
              </div>
              <div>
                <div className="num text-[20px] leading-7 text-ink">{selected.instructors.length}</div>
                <div className="text-[12px] leading-4 text-ink-2">instructors affected</div>
              </div>
            </div>

            {selected.published && selected.instructors.length > 0 && confirmationsOn && (
              <p className="mt-5 text-[13px] leading-[19px] text-ink-2">
                <span className="num">{selected.instructors.filter((i) => i.confirmed_at).length}</span> of{" "}
                <span className="num">{selected.instructors.length}</span> have confirmed the month.
                {selected.instructors.some((i) => !i.confirmed_at && !i.reachable) && (
                  <> Somebody with no login cannot confirm from the app — you can confirm for them once they have said yes.</>
                )}
              </p>
            )}

            {/* Decision 59: re-send the month's schedule email (the publish-time
                send is once-per-month, and at Reform it went out before most
                instructors had logins). */}
            {selected.published && (selected.instructors.length > 0 || selected.coaches_pending) && (
              <form action={resendMonthRoster} className={confirmationsOn ? "mt-3" : "mt-5"}>
                <input type="hidden" name="month" value={selected.month} />
                {/* Decision 139: opened early, the coaches hear when this is pressed. */}
                {selected.coaches_pending && (
                  <p className="mb-2 max-w-[60ch] border-l-[3px] bg-amber-tint px-3 py-2 text-[13px] leading-[19px] text-ink"
                     style={{ borderLeftColor: "var(--amber-deep)" }}>
                    <span className="font-medium">{OPEN_EARLY_STATE}</span>{" "}
                    Members can book every class in {selected.label}, with or without a coach.
                    No roster, open shift or assignment email goes out for this month until you
                    press the button below.
                  </p>
                )}
                <button className={buttonQuietClass}>Send this month&rsquo;s schedule to instructors</button>
                <p className="mt-1.5 max-w-[60ch] text-[12px] leading-[17px] text-ink-3">
                  One email to each instructor with a login and a class this month.
                  {confirmationsOn
                    ? " It asks them to confirm."
                    : " It states their classes and the cover rule — no confirmation asked."}
                </p>
              </form>
            )}

            {selected.instructors.length > 0 && (
              <ul className={`${selected.published ? "mt-2" : "mt-5"} divide-y divide-line rounded border border-line bg-surface`}>
                {selected.instructors.map((i) => (
                  <li key={i.instructor_id} className="flex items-baseline justify-between gap-3 px-3.5 py-2.5">
                    <span className="text-[13px] leading-[18px] text-ink">
                      <Link href={`/instructors/${i.instructor_id}`} className="hover:underline">{i.name}</Link>
                      {!i.reachable && (
                        <span className="block text-[12px] leading-4 text-ink-3">no login — cannot be emailed</span>
                      )}
                    </span>
                    <span className="flex shrink-0 items-center gap-3">
                      <span className="num text-right text-[12px] leading-4 text-ink-2">
                        {i.classes} {i.classes === 1 ? "class" : "classes"}
                        {selected.published && confirmationsOn && (
                          <span className="block text-ink-3">{rosterState(i)}</span>
                        )}
                        {selected.published && !confirmationsOn && !i.reachable && (
                          <span className="block text-ink-3">no login</span>
                        )}
                      </span>
                      {selected.published && confirmationsOn && !i.confirmed_at && (
                        <form action={confirmRosterFor}>
                          <input type="hidden" name="month" value={selected.month} />
                          <input type="hidden" name="instructor_id" value={i.instructor_id} />
                          <button className={buttonQuietClass} title="Record that they have said yes some other way">
                            Confirm for them
                          </button>
                        </form>
                      )}
                    </span>
                  </li>
                ))}
              </ul>
            )}

            {/* Decision 42a — clear every instructor assignment in the month.
                On a published month members have booked into, an OWNER may still
                clear it with an explicit acknowledgement (bookings untouched,
                every class becomes an open shift); a MANAGER sees the refusal.
                Any other month is offered the ordinary clear. */}
            {selected.instructors.length > 0 && (
              <div className="mt-6 rounded border border-line bg-surface p-4">
                <SectionLabel>Clear assignments</SectionLabel>
                {selected.published && selected.bookings > 0 ? (
                  ctx.role === "owner" ? (
                    <div className="mt-2">
                      <ClearMonthButton month={selected.month} label={selected.label}
                                        members={selected.booking_members}
                                        classes={selected.booking_classes} />
                    </div>
                  ) : (
                    <p className="mt-2 max-w-[60ch] text-[13px] leading-[19px] text-ink-2">
                      This month is published and members have booked into it — change assignments
                      class by class from the{" "}
                      <Link href="/schedule" className="underline underline-offset-4">Schedule</Link> instead.
                    </p>
                  )
                ) : (
                  <div className="mt-2">
                    <ClearMonthButton month={selected.month} label={selected.label} />
                  </div>
                )}
              </div>
            )}

            {/* G: what a silent roster will carry into this month, and what it
                will not. Shown only when the switch is on and someone is past
                their deadline; the nightly sweep does the same, this is the
                manager doing it now and seeing why anything was left. */}
            {carry?.enabled && carry.instructors.length > 0 && (
              <div className="mt-6 rounded border border-line bg-surface p-4">
                <div className="flex items-baseline justify-between gap-3">
                  <SectionLabel>Carry forward on silence</SectionLabel>
                  <form action={carryForwardNow}>
                    <input type="hidden" name="month" value={selected.month} />
                    <button className={buttonQuietClass}>Carry forward now</button>
                  </form>
                </div>
                <p className="mt-2 text-[13px] leading-[19px] text-ink-2">
                  {carry.instructors.length} {carry.instructors.length === 1 ? "instructor has" : "instructors have"} said
                  nothing past the deadline. Last month’s confirmed classes will be assigned into this month’s open slots.
                </p>
                <ul className="mt-3 space-y-3">
                  {carry.instructors.map((i) => (
                    <li key={i.instructor_id} className="border-t border-line pt-3">
                      <p className="text-[13px] font-medium leading-[18px] text-ink">
                        {i.instructor_name} — <span className="num">{i.carry_count}</span> {i.carry_count === 1 ? "class" : "classes"} will carry
                      </p>
                      {i.report.length > 0 && (
                        <ul className="mt-1.5 space-y-1">
                          {i.report.map((r, n) => (
                            <li key={n} className="text-[12px] leading-[17px] text-ink-2">
                              <span className="text-ink">{r.label}</span> — {r.reason}
                              {!r.carried && <span className="text-ink-3"> · not carried</span>}
                            </li>
                          ))}
                        </ul>
                      )}
                    </li>
                  ))}
                </ul>
              </div>
            )}

            {selected.published ? (
              <p className="mt-5 max-w-[60ch] text-[13px] leading-[19px] text-ink-2">
                Published {selected.published_at ? when(selected.published_at) : ""}
                {selected.auto && " automatically when publication was turned on — it had already started, or members had already booked into it, so nobody was sent a roster"}
                . Members can book it. A class you add to it now is bookable straight away and
                its instructor is told on its own.
              </p>
            ) : selected.is_past ? (
              <p className="mt-5 text-[13px] leading-[19px] text-ink-2">
                This month has ended and is on the record whatever anybody presses.
              </p>
            ) : selected.classes === 0 ? (
              <p className="mt-5 max-w-[60ch] text-[13px] leading-[19px] text-ink-2">
                Nothing on the calendar for {selected.label} yet. Your recurring classes
                fill it as the{" "}
                <Link href="/settings" className="underline underline-offset-4">horizon</Link>{" "}
                reaches it, or add classes on the{" "}
                <Link href="/schedule" className="underline underline-offset-4">schedule</Link>.
              </p>
            ) : (
              <PublishForm
                month={selected.month}
                label={selected.label}
                openShifts={selected.open_shifts}
                unreachable={selected.instructors.filter((i) => !i.reachable).map((i) => i.name)}
              />
            )}

            {!selected.published && selected.is_current && selected.classes > 0 && (
              <p className="mt-3 max-w-[60ch] border-l-[3px] bg-coral-tint px-3 py-2 text-[13px] leading-[19px] text-ink"
                 style={{ borderLeftColor: "var(--coral)" }}>
                <span className="font-medium">This month is not published.</span> Members
                cannot see or book anything in it until it is.
              </p>
            )}
          </section>
        )}
      </div>
    </AppShell>
  );
}
