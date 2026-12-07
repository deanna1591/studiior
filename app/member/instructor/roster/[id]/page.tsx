import { planPrices } from "@/lib/plan-prices";
import { isOnSale } from "@/lib/plan-sale";
import { withPrice } from "@/lib/promo";
import Link from "next/link";
import { accentSolid } from "@/lib/accent-pair";
import { instructorScreen } from "@/lib/instructor";
import InstructorShell from "@/components/instructor/shell";
import { AskForCover, CheckIn } from "../../actions-ui";
import { markGuide } from "../../actions";
import GuideHint from "@/components/instructor/guide-hint";
import { HINTS } from "@/lib/instructor-guide";
import ClassTag from "@/components/instructor/class-tag";
import ScanCheckIn from "@/components/instructor/scan-check-in";
import CheckinBanner from "@/components/instructor/checkin-banner";
import { coverRequestAllowed } from "@/lib/cover-window";
import { AddWalkIn, DeskPay, type DeskPlan } from "../../desk-ui";
import { InstructorAddMember } from "@/components/instructor/add-member";
import MarkAttended from "@/components/staff/mark-attended";
import MarkNoShow from "@/components/staff/mark-no-show";
import ReservationChip, { type SeatState } from "@/components/staff/reservation-chip";
import SeatFeeActions from "@/components/staff/seat-fee-actions";
import { formatMoney as fmtFee } from "@/lib/format-money";
import { coachCanUndoNoShow } from "@/lib/roster-undo";

export const dynamic = "force-dynamic";

type Member = {
  booking_id: string; member_id: string; name: string; avatar_url: string | null;
  booking_status: string; checked_in: boolean; first_timer: boolean; birthday: boolean;
  pinned_notes: { category: string; body: string }[];
};
type Roster = {
  occurrence_id: string; name: string; local_time: string; local_date: string;
  capacity: number; booked: number; status: string;
  tier: string | null; flex_deadline_short: string | null;
  members: Member[]; can_check_in: boolean; live: boolean; withheld: string;
};

/**
 * THE ROSTER — the screen that makes an instructor good at their job.
 *
 * Knowing about the shoulder BEFORE the class rather than after. What that
 * takes is a name, a face, whether they have been before, and whatever the
 * studio has pinned.
 *
 * What is NOT here is decided in the database, not in this file:
 * instructor_roster() never returns a contact detail, never returns a document,
 * and never returns a managers-only note. §14 keeps all three with the office,
 * and putting the rule in the reader means no future screen can forget it.
 */
export default async function RosterPage({ params }: { params: { id: string } }) {
  const { ctx, supabase } = await instructorScreen();
  const [{ data, error }, { data: notesData }, { data: colleaguesData }, { data: settings }, { data: occRow }, { data: studio }, { data: payData }, { data: planData }, { data: seatData }, prices] = await Promise.all([
    supabase.rpc("instructor_roster", { p_occurrence_id: params.id }),
    // Decision 78c: a drifting member's heads-up + their usual class (null when
    // retention tasks are off; the reader is guarded to this class's instructor).
    supabase.rpc("instructor_roster_notes", { p_occurrence_id: params.id }),
    // Decision 58: who an "ask for cover" can be directed to.
    supabase.rpc("instructor_colleagues", { p_instructor_id: ctx.instructor_id }),
    // Decision 58 amendment: whether a directed confirm is final at once.
    supabase.from("studio_settings").select("cover_auto_accept_enabled")
      .eq("studio_id", ctx.studio_id).maybeSingle(),
    // FIX B: the class start instant, so cover is offered only before it starts.
    supabase.from("class_occurrences").select("starts_at, attendance_finalised_at, cancellation_cause, held_open_until").eq("id", params.id).maybeSingle(),
    supabase.from("studios").select("contact_email, contact_phone, currency").eq("id", ctx.studio_id).maybeSingle(),
    // Decision 81a: per-booking pay state (an instructor is denied `payments` by
    // RLS, so the marker/buttons read through this instructor-scoped reader),
    // and the studio's sellable plans for the "Sold a plan at desk" sheet.
    supabase.rpc("instructor_roster_pay", { p_occurrence: params.id }),
    supabase.from("membership_plans").select("id, name, price_cents, sale_starts_at, sale_ends_at")
      .eq("studio_id", ctx.studio_id).eq("visibility", "public").eq("status", "active")
      .order("price_cents"),
    // Decision 103 (i): the reservation chip per free first class seat.
    supabase.rpc("occurrence_free_seat_states", { p_occurrence_id: params.id }),
    // Decision 117: the plans priced now, so the desk charges the sale price.
    planPrices(supabase, ctx.studio_id),
  ]);
  const seatState = new Map<string, SeatState>(
    ((seatData ?? []) as SeatState[]).map((x) => [x.booking_id, x]));
  const currency = studio?.currency ?? "USD";
  // Decision 24 (a): plans capped by the number ever sold read "Sold out".
  const { data: soldStates } = await supabase.rpc("plan_sold_states", { p_studio_id: ctx.studio_id });
  const soldOutIds = new Set((soldStates ?? []).filter((x) => x.sold_out).map((x) => x.plan_id));
  const plans = ((planData ?? []) as (DeskPlan & { sale_starts_at: string | null; sale_ends_at: string | null })[])
    .map(({ sale_starts_at, sale_ends_at, ...p }) => ({ ...withPrice(p, prices), sold_out: soldOutIds.has(p.id),
      not_on_sale: !isOnSale({ sale_starts_at, sale_ends_at }) }));
  const pay = new Map<string, { member_id: string; payment_source: string; paid: boolean; due_cents: number | null }>(
    ((payData ?? []) as { booking_id: string; member_id: string; payment_source: string; paid: boolean; due_cents: number | null }[])
      .map((p) => [p.booking_id, p]),
  );
  const r = data as Roster | null;
  const classStarted = occRow?.starts_at ? new Date(occRow.starts_at).getTime() <= Date.now() : false;
  // Once the class has started and the check-in window has shut, check-in would
  // refuse; Mark attended (Decision 35 a) is the way in until finalisation.
  const afterWindow = classStarted && !(data as Roster | null)?.live;
  // FIX B: a cover request is only open before the class starts (comparing
  // instants; request_cover refuses a started class too, even on a stale page).
  const coverOpen = occRow?.starts_at
    ? coverRequestAllowed(Date.now(), new Date(occRow.starts_at).getTime())
    : true;
  const studioContact = [studio?.contact_email, studio?.contact_phone].filter(Boolean).join(" · ");
  const colleagues = ((colleaguesData ?? []) as { instructor_id: string; display_name: string; has_login: boolean }[])
    .map((c) => ({ id: c.instructor_id, name: c.display_name, hasLogin: c.has_login }));
  const autoAccept = settings?.cover_auto_accept_enabled ?? false;
  // Decision 78c: member_id → { drifting, usual_class } for the roster chip.
  const notes = new Map<string, { drifting: boolean; usual_class: string | null }>(
    ((notesData ?? []) as { member_id: string; drifting: boolean; usual_class: string | null }[])
      .map((n) => [n.member_id, { drifting: n.drifting, usual_class: n.usual_class }]),
  );

  if (error || !r) {
    return (
      <InstructorShell ctx={ctx} title="Class">
        <div className="m-card border-l-[3px] px-3 py-2.5" style={{ borderLeftColor: "var(--coral)" }}>
          <p className="text-[15px] leading-6 text-ink">
            {error?.message?.includes("not your class")
              ? "That is not one of your classes."
              : "This could not be read."}
          </p>
          {error && <p className="num mt-1 text-[11px] leading-4 text-ink-2">{error.message}</p>}
          <Link href="/instructor/schedule" className="m-sub mt-2 inline-block text-ink-2 underline underline-offset-4">
            Back to my schedule
          </Link>
        </div>
      </InstructorShell>
    );
  }

  const day = new Intl.DateTimeFormat("en-GB", {
    timeZone: "UTC", weekday: "long", day: "numeric", month: "long",
  }).format(new Date(`${r.local_date}T00:00:00Z`));

  return (
    <InstructorShell ctx={ctx} title={r.name}>
      {/* Decision 85: first-time hint on the roster. */}
      {!ctx.hints_seen?.roster && (
        <GuideHint text={HINTS.roster.text}
          onDismiss={async () => { "use server"; return markGuide("roster"); }} />
      )}
      <div className="-mt-3 mb-4 flex items-center gap-2">
        <p className="m-sub text-ink-2">
          {day} at <span className="num">{r.local_time}</span> ·{" "}
          <span className="num">{r.booked}</span>/<span className="num">{r.capacity}</span> booked
        </p>
        <ClassTag tier={r.tier} flexDeadlineShort={r.flex_deadline_short}
          guaranteesEnabled={ctx.guaranteesEnabled} flexEnabled={ctx.flexEnabled} />
      </div>

      {/* Decision 82(a): the "check everyone in" banner, while the class is live
          (check-in open until 30 min after it ends). Dismiss is per class. */}
      {r.live && <CheckinBanner occurrenceId={r.occurrence_id} />}

      {/* Decision 35 §4: scan a member's QR to check them in. Shown only when
          the check-in window is open and somebody is booked (there is nobody to
          scan otherwise). The typed/tap Check in on each row stays below. */}
      {r.can_check_in && r.members.some((m) => !m.checked_in && m.booking_status === "booked") && (
        <ScanCheckIn studioId={ctx.studio_id} occurrenceId={r.occurrence_id} />
      )}

      {r.members.length === 0 ? (
        <div className="m-card px-4 py-6">
          <p className="text-[15px] leading-6 text-ink">Nobody booked in yet.</p>
          <p className="m-sub mt-1 text-ink-3">
            Anyone who books appears here, with anything the studio has pinned about them.
          </p>
        </div>
      ) : (
        <ul className="space-y-2">
          {r.members.map((m) => (
            <li key={m.booking_id} className="m-card px-3 py-3">
              {/* Step 16b: the name wraps and is never truncated; the actions stack
                  on the right and keep their place. */}
              <div className="flex items-start gap-3">
                <span className="flex h-10 w-10 shrink-0 items-center justify-center overflow-hidden rounded-full"
                      style={{ background: "var(--accent-chip)", color: "var(--ink)" }}>
                  {m.avatar_url
                    /* eslint-disable-next-line @next/next/no-img-element */
                    ? <img src={m.avatar_url} alt="" className="h-full w-full object-cover" />
                    : <span className="text-[15px] font-semibold">{m.name.charAt(0)}</span>}
                </span>
                <span className="min-w-0 flex-1">
                  <span className="block break-words text-[15px] leading-5 text-ink" data-testid="roster-name">{m.name}</span>
                  <span className="m-sub block text-ink-3">
                    {m.checked_in ? "Here" : m.booking_status === "no_show" ? "Did not come" : "Booked"}
                  </span>
                </span>
                {/* §8 gives an instructor check-in. It does NOT give them
                    "correct a no-show" or "add a walk-in", so those are absent
                    rather than drawn and refused. */}
                <span className="flex shrink-0 flex-col items-end gap-1.5">
                {r.can_check_in && !m.checked_in && m.booking_status === "booked" && !afterWindow && (
                  <CheckIn studioId={ctx.studio_id} occurrenceId={r.occurrence_id}
                           bookingId={m.booking_id} memberId={m.member_id} />
                )}
                {/* Decision 35 (a): after the class has started, until the day is
                    finalised, the coach marks a booked member attended. */}
                {!m.checked_in && m.booking_status === "booked"
                  && afterWindow && !occRow?.attendance_finalised_at && (
                  <MarkAttended bookingId={m.booking_id} occurrenceId={r.occurrence_id} />
                )}
                {/* Decision 35 (e): a no-show marked by mistake is switched back
                    by the class's coach until the day is finalised (the same
                    function staff use). After that, owners and managers only. */}
                {coachCanUndoNoShow(m, classStarted, !!occRow?.attendance_finalised_at) && (
                  <MarkAttended bookingId={m.booking_id} occurrenceId={r.occurrence_id} />
                )}
                {/* Decision 35 (b): once the class has started, until the day is
                    finalised, the coach marks a booked member a no-show. */}
                {!m.checked_in && m.booking_status === "booked"
                  && classStarted && !occRow?.attendance_finalised_at && (
                  <MarkNoShow bookingId={m.booking_id} occurrenceId={r.occurrence_id}
                              firstName={m.name.split(" ")[0] ?? ""} />
                )}
                </span>
              </div>

              {(m.first_timer || m.birthday || notes.get(m.member_id)?.drifting || seatState.has(m.booking_id)) && (
                <div className="mt-2 flex flex-wrap gap-1.5">
                  <ReservationChip s={seatState.get(m.booking_id)} />
                  {seatState.get(m.booking_id)?.state === "at_studio" && (
                    <SeatFeeActions bookingId={m.booking_id} occurrenceId={r.occurrence_id}
                                    state="at_studio" canChoose={false}
                                    feeText={fmtFee(seatState.get(m.booking_id)!.fee_cents ?? 0, seatState.get(m.booking_id)!.currency ?? "")} />
                  )}
                  {/* A MEMBER'S FIRST EVER CLASS is the one thing an instructor
                      most needs to know, and the fact that decides how the next
                      hour goes. */}
                  {m.first_timer && (
                    <span className="rounded-full px-2.5 py-1 text-[12px] font-semibold leading-4"
                          title="Their first class is on us. They're in their intro window. A warm welcome goes a long way."
                          style={accentSolid()}>
                      First ever class
                    </span>
                  )}
                  {/* Decision 78c: a regular whose rhythm has slipped. A warm
                      "good to see you back" is the whole point. */}
                  {!m.first_timer && notes.get(m.member_id)?.drifting && (
                    <span className="rounded-full px-2.5 py-1 text-[12px] leading-4"
                          title={notes.get(m.member_id)?.usual_class
                            ? `Usually comes to ${notes.get(m.member_id)!.usual_class}. A "good to see you back" goes a long way.`
                            : `Hasn't been in a while. A "good to see you back" goes a long way.`}
                          style={{ background: "var(--amber-tint)", color: "var(--ink)" }}>
                      Hasn&rsquo;t been in a while
                    </span>
                  )}
                  {m.birthday && (
                    <span className="rounded-full px-2.5 py-1 text-[12px] leading-4"
                          style={{ background: "var(--accent-chip)", color: "var(--ink)" }}>
                      Birthday today
                    </span>
                  )}
                </div>
              )}

              {m.pinned_notes.length > 0 && (
                <ul className="mt-2 space-y-1.5">
                  {m.pinned_notes.map((n, i) => (
                    <li key={i} className="rounded-lg px-2.5 py-2 text-[13px] leading-[19px] text-ink"
                        style={{
                          background: n.category === "injury" || n.category === "medical"
                            ? "var(--coral-tint)" : "var(--paper)",
                          borderLeft: n.category === "injury" || n.category === "medical"
                            ? "3px solid var(--coral)" : "3px solid var(--line-2)",
                        }}>
                      {n.body}
                    </li>
                  ))}
                </ul>
              )}

              {/* Decision 81a: take a desk payment / sell a plan. "Paid at desk"
                  shows on an unpaid drop-in only; "Sold a plan" on any row. */}
              {(() => {
                const p = pay.get(m.booking_id);
                if (!p) return null;
                const unpaid = p.payment_source === "drop_in" && !p.paid;
                if (!unpaid && plans.length === 0) return null;
                return (
                  <DeskPay occurrenceId={r.occurrence_id} memberId={m.member_id} bookingId={m.booking_id}
                           unpaidDropin={unpaid} dueCents={p.due_cents} currency={currency} plans={plans} />
                );
              })()}
            </li>
          ))}
        </ul>
      )}

      {/* Decision 81a: add a walk-in to this class.
          Decision 100 (b): add an existing member (the picker), which during the
          class is a late add marked attended. */}
      {r.status === "scheduled" && (
        <div className="mt-5 flex flex-wrap gap-2">
          <AddWalkIn occurrenceId={r.occurrence_id} currency={currency} tz={ctx.timezone} timeFormat={ctx.time_format} />
          <InstructorAddMember occurrenceId={r.occurrence_id} timeZone={ctx.timezone} timeFormat={ctx.time_format} />
        </div>
      )}

      {/* Decision 129 (a): a late class that did not fill, before it starts. */}
      {r.status === "cancelled" && occRow?.cancellation_cause === "unmet_minimum" && occRow?.held_open_until
        && occRow?.starts_at && new Date(occRow.starts_at).getTime() > Date.now() && (
        <AddWalkIn occurrenceId={r.occurrence_id} currency={currency} tz={ctx.timezone} timeFormat={ctx.time_format}
                   reopenAt={r.local_time} />
      )}

      {r.status === "scheduled" && (coverOpen ? (
        <AskForCover occurrenceId={r.occurrence_id} colleagues={colleagues} autoAccept={autoAccept} />
      ) : (
        <div className="m-card mt-5 px-4 py-3">
          <p className="text-[15px] leading-6 text-ink">
            This class has started. If you can&rsquo;t teach it, call the studio.
          </p>
          {studioContact && <p className="m-sub mt-1 text-ink-2">{studioContact}</p>}
        </div>
      ))}

      <p className="m-sub mt-5 text-ink-3">{r.withheld}</p>
    </InstructorShell>
  );
}
