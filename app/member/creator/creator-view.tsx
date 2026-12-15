import Link from "next/link";
import { creatorSteps, monthName, ordinal, roundView, type Round } from "@/lib/creator";
import { BookSession, CancelSession, Followers } from "./parts";
import { CANCEL_CLOSED, creatorSessionState, sessionCancel } from "@/lib/creator";
import { statusLine, type Progress } from "@/lib/creator-status";
import { upsellLine, type Upsell } from "@/lib/creator-shell";
import { InsightsSection, PostSection } from "./deliverables";
import { PrizeSection, ReelsSection } from "./prize";
import OpenAt from "./open-at";
import { openBlock } from "@/lib/creator-open";
import { FORMULA_LINE, NUMBERS_LINE } from "@/lib/creator-points";

export type Session = { id: string; starts_at: string; ends_at: string; name: string; instructor: string | null; seats_left: number; month: string };
export type Campaign = {
  applicant_id: string; campaign_id: string; campaign_name: string; status: string; rights: string | null;
  follower_count: number | null; posting_days: number; insights_days: number; selection_day: number; deliverables?: string[] | null;
  links_only_from?: string | null;
  credits_left: number; decision: string | null; rounds: Round[]; sessions: Session[];
  booking: { id: string; occurrence_id: string; status: string; starts_at: string; ends_at: string; name: string;
             confirmed?: boolean; waiting_for?: number | null; cancel_by?: string | null } | null;
  progress: Progress | null;
};
export type Home = { campaigns: Campaign[]; timezone: string; time_format: string; today: string; first_name: string;
                     waiver_needed: boolean; upsell?: Upsell | null };

/**
 * Decision 134: the creator's page body, drawn by /creator and, read only, by
 * the staff "Preview as creator" (Decision 134 (f)). Everything comes from
 * creator_home (or creator_home_preview, which returns the same shape).
 */
export default function CreatorView({ home, thumbs, studioId, fallbackTz, fallbackFormat, open = null }: {
  home: Home; thumbs: Record<string, string>; studioId: string; fallbackTz: string; fallbackFormat: string;
  // Decision 134 (l) part 6: the form or list to open at, from ?open.
  open?: string | null;
}) {
  const fixOf = (d: { fix_note?: string | null } | null | undefined) => !!d?.fix_note;
  const at = openBlock(open, {
    postFix: home.campaigns.some((c) => fixOf(c.progress?.post)),
    insightsFix: home.campaigns.some((c) => c.progress?.insights_step !== false && fixOf(c.progress?.insights)),
  });
  const tz = home.timezone ?? fallbackTz;
  const h12 = (home.time_format ?? fallbackFormat) === "12h";
  const when = (iso: string) => new Intl.DateTimeFormat("en-GB", {
    timeZone: tz, weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", hour12: h12,
  }).format(new Date(iso)).replace(/\b(am|pm)\b/, (m) => m.toUpperCase());

  const upsell = upsellLine(home.upsell);
  const nowIso = new Date().toISOString();
  // Decision 134 (j) note: after a late cancel or a no-show the Intro Offer card
  // sits in What's next, under "Free class used"; otherwise at the end, as before.
  const missedAbove = !!upsell && !!home.upsell?.missed
    && home.campaigns.some((c) => c.progress?.status === "late_cancelled" || c.progress?.status === "no_show");
  return (
    <>
      <OpenAt block={at} />
      {home.campaigns.length === 0 ? (
        <div className="m-card p-5" data-testid="creator-none">
          {/* Decision 134 (g): a member with no creator side. */}
          <p className="m-body text-ink">Not part of the creator programme</p>
          <Link href="/" className="m-sub mt-2 inline-block font-semibold underline underline-offset-4 text-ink">Back to Home</Link>
        </div>
      ) : home.campaigns.map((c) => {
        const view = roundView(c.rounds, home.today);
        const live = c.booking && ["booked", "pending_payment", "waitlisted"].includes(c.booking.status);
        const cancel = sessionCancel(c.booking, nowIso);
        const missed = c.progress?.status === "late_cancelled" || c.progress?.status === "no_show";
        const steps = creatorSteps({ booking: c.booking, posting_days: c.posting_days,
                                     insights_days: c.insights_days, selection_day: c.selection_day,
                                     deliverables: c.deliverables, links_only_from: c.links_only_from,
                                     progress: c.progress }, tz);
        const p = c.progress;
        // Decision 134 (c): a winner sees their prize and Reels instead of the round's steps.
        const winner = !!p && (p.status.startsWith("winner") || p.status === "prize_ended");
        const attended = !!p?.session_day && !winner;
        const postIn = !!p?.post?.first_submitted_at;
        const thisMonth = `${home.today.slice(0, 7)}-01`;
        const canBook = c.status === "open" && c.credits_left > 0 && !live && c.decision == null;
        const byMonth = view.months.map((m) => ({ m, list: c.sessions.filter((s) => s.month === m) }));
        return (
          <div key={c.applicant_id} className="space-y-4" data-testid="creator-campaign">
            <div>
              <p className="m-micro uppercase tracking-wide text-ink-3">{c.campaign_name}</p>
              <h1 className="m-head text-[22px] leading-7 text-ink">Hi {home.first_name}!</h1>
              {/* Decision 134 (b): where they are, in one line. */}
              <p className="m-body mt-1 font-semibold text-ink" data-testid="creator-status-line">{statusLine(p)}</p>
            </div>

            {home.waiver_needed && (
              <div className="m-card p-4">
                <p className="m-body text-ink">Please sign the studio waiver before your class.</p>
                <Link href="/waiver?next=/creator" className="m-sub mt-1 inline-block text-ink underline underline-offset-4">Sign the waiver</Link>
              </div>
            )}

            {winner && p && <PrizeSection progress={p} />}
            {winner && p && <ReelsSection progress={p} />}

            {c.booking && !winner && (
              <section className="m-card p-5" data-testid="creator-booking">
                <p className="m-micro uppercase tracking-wide text-ink-3">Your session</p>
                <p className="m-head mt-1 text-[18px] text-ink">{c.booking.name}</p>
                <p className="m-body text-ink-2">{when(c.booking.starts_at)}</p>
                {c.booking.status === "waitlisted" && <p className="m-sub mt-1 text-ink-2">You are on the waitlist.</p>}
                {/* Decision 134 (a): a creator session runs like flex. */}
                {c.booking.status === "booked" && <SessionState confirmed={!!c.booking.confirmed} waitingFor={c.booking.waiting_for ?? null} />}
                {c.booking.status === "attended" && <p className="m-sub mt-1 text-ink-2">You came. Thank you!</p>}
                {/* Decision 134 (j): the cut-off, and no button after it. */}
                {cancel?.cancelBy && (
                  <p className="m-sub mt-2 text-ink-2" data-testid="creator-cancel-by">Cancel by {when(cancel.cancelBy)}</p>
                )}
                {cancel?.closed && (
                  <p className="m-sub mt-2 text-ink-2" data-testid="creator-cancel-closed">{CANCEL_CLOSED}</p>
                )}
                {live && cancel?.canCancel && <CancelSession bookingId={c.booking.id} />}
              </section>
            )}

            {attended && p && (
              <PostSection startOpen={at === "post"} applicantId={c.applicant_id} studioId={studioId} campaignId={c.campaign_id}
                           progress={p} thumbs={thumbs} timeZone={tz} />
            )}
            {attended && p && postIn && p.insights_step !== false && (
              <InsightsSection startOpen={at === "insights"} applicantId={c.applicant_id} studioId={studioId} campaignId={c.campaign_id}
                               progress={p} thumbs={thumbs} timeZone={tz} />
            )}

            {!winner && <section className="m-card p-5" data-testid="creator-steps">
              <p className="m-micro uppercase tracking-wide text-ink-3">What&rsquo;s next</p>
              <ol className="mt-2 space-y-2">
                {steps.map((s) => (
                  <li key={s.key} className="flex items-start gap-3">
                    <span aria-hidden className="mt-0.5 inline-flex h-5 w-5 shrink-0 items-center justify-center rounded-full border border-line-2 text-[12px]"
                          style={s.done ? { background: "var(--accent-solid)", color: "var(--accent-on-solid, #fff)", borderColor: "transparent" } : undefined}>
                      {s.done ? "✓" : ""}
                    </span>
                    <span>
                      <span className={`m-body block ${s.done ? "text-ink-2" : "text-ink"}`}>{s.label}</span>
                      {s.when && <span className="m-sub block text-ink-3">{s.when}</span>}
                    </span>
                  </li>
                ))}
              </ol>
              {missed && missedAbove && home.upsell && <UpsellCard line={upsell!} planId={home.upsell.plan_id} inset />}
              <p className="m-micro mt-2 text-ink-3">Times are {tz.replace("_", " ")} time.</p>
            </section>}

            {canBook && (
              <section className="m-card p-5" data-testid="creator-sessions">
                <p className="m-micro uppercase tracking-wide text-ink-3">Pick your free session</p>
                {view.lines.map((l) => <p key={l} className="m-body mt-2 font-semibold text-ink" data-testid="round-full">{l}</p>)}
                {byMonth.map(({ m, list }) => list.length === 0 && m > thisMonth ? (
                  // Decision 134 (b): next month is open but nothing is on the timetable yet.
                  <p key={m} className="m-sub mt-3 text-ink-2" data-testid="creator-month-soon">{monthName(m)} sessions will be posted soon.</p>
                ) : (
                  <div key={m} className="mt-3">
                    <p className="m-sub font-semibold text-ink">{monthName(m)}</p>
                    {list.length === 0 ? (
                      <p className="m-sub text-ink-3">No creator sessions on the timetable yet.</p>
                    ) : (
                      <ul className="mt-1 divide-y divide-line">
                        {list.map((s) => (
                          <li key={s.id} className="flex items-center justify-between gap-3 py-2.5">
                            <span>
                              <span className="m-body block text-ink">{when(s.starts_at)}</span>
                              <span className="m-sub block text-ink-3">
                                {s.name}{s.instructor ? ` with ${s.instructor}` : ""} · {s.seats_left > 0 ? `${s.seats_left} ${s.seats_left === 1 ? "spot" : "spots"} left` : "Full, join the waitlist"}
                              </span>
                            </span>
                            <BookSession occurrenceId={s.id} />
                          </li>
                        ))}
                      </ul>
                    )}
                  </div>
                ))}
                {byMonth.length === 0 && view.lines.length === 0 && (
                  <p className="m-sub mt-2 text-ink-3">No months are open right now.</p>
                )}
              </section>
            )}
            {c.status === "paused" && !live && (
              <p className="m-sub text-ink-2">Creator Collab is paused for now. We will email you when it reopens.</p>
            )}

            {/* Decision 134 (p) part 8: how the round is ranked, in the creator's words. */}
            <section className="m-card p-5" data-testid="creator-ranking">
              <p className="m-micro uppercase tracking-wide text-ink-3">How the round is ranked</p>
              <p className="m-sub mt-1 text-ink-2">{NUMBERS_LINE}</p>
              <p className="m-sub mt-2 text-ink">{FORMULA_LINE}</p>
              <p className="m-sub mt-2 text-ink-2">Your Reel is the post we score, on its numbers about a week after you posted it. Please keep your account public so we can read them.</p>
            </section>

            <section className="m-card p-5">
              <Followers applicantId={c.applicant_id} value={c.follower_count} />
            </section>

            {c.rights && (
              <section className="m-card p-5">
                <p className="m-micro uppercase tracking-wide text-ink-3">Posting and rights</p>
                <p className="m-sub mt-1 whitespace-pre-line text-ink-2">{c.rights}</p>
              </section>
            )}
            <p className="m-micro text-ink-3">Winners for each month are picked on the {ordinal(c.selection_day)} of the following month.</p>
          </div>
        );
      })}
      {/* Decision 134 (f) and (g): a quiet card for a creator with no real plan who came to class. */}
      {upsell && home.upsell && !missedAbove && <UpsellCard line={upsell} planId={home.upsell.plan_id} className="mt-4" />}
    </>
  );
}

function UpsellCard({ line, planId, className = "", inset = false }: { line: string; planId: string; className?: string; inset?: boolean }) {
  return (
    <section className={inset ? "mt-3 border-t border-line-2 pt-3" : `m-card p-5 ${className}`} data-testid="creator-upsell">
      <p className="m-body text-ink">{line}</p>
      <Link href={`/buy/${planId}`} className="m-sub mt-3 inline-block rounded-full px-4 py-2 font-semibold"
            style={{ background: "var(--accent-solid)", color: "var(--accent-on-solid, #fff)" }}>
        Buy
      </Link>
    </section>
  );
}


/** Decision 134 (a): "Waiting for {n} more" on a pending booking, "✓ Session confirmed" once it runs. */
function SessionState({ confirmed, waitingFor }: { confirmed: boolean; waitingFor: number | null }) {
  const label = creatorSessionState({ confirmed, waitingFor });
  if (!label) return null;
  return (
    <span data-testid="creator-session-state"
          className="m-micro mt-2 inline-block rounded-full px-2.5 py-1 font-semibold"
          style={confirmed
            ? { background: "var(--accent-solid)", color: "var(--accent-on-solid, #fff)" }
            : { background: "var(--line)", color: "var(--ink)" }}>
      {label}
    </span>
  );
}
