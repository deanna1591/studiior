import Link from "next/link";
import { memberScreen } from "@/lib/member";
import MemberShell from "@/components/member/shell";
import { creatorSteps, monthName, ordinal, roundView, type Round } from "@/lib/creator";
import { BookSession, CancelSession, Followers } from "./parts";
import { creatorSessionState } from "@/lib/creator";
import { statusLine, type Progress } from "@/lib/creator-status";
import { InsightsSection, PostSection } from "./deliverables";
import { PrizeSection, ReelsSection } from "./prize";

export const dynamic = "force-dynamic";

type Session = { id: string; starts_at: string; ends_at: string; name: string; instructor: string | null; seats_left: number; month: string };
type Campaign = {
  applicant_id: string; campaign_id: string; campaign_name: string; status: string; rights: string | null;
  follower_count: number | null; posting_days: number; insights_days: number; selection_day: number;
  credits_left: number; decision: string | null; rounds: Round[]; sessions: Session[];
  booking: { id: string; occurrence_id: string; status: string; starts_at: string; ends_at: string; name: string;
             confirmed?: boolean; waiting_for?: number | null } | null;
  progress: Progress | null;
};
type Home = { campaigns: Campaign[]; timezone: string; time_format: string; today: string; first_name: string; waiver_needed: boolean };

/**
 * Decision 134: the creator's page. This month's creator sessions with seats
 * left (or the "full" line and next month), the booked session, what is done
 * and next and by when in the studio's time zone, the follower count, and the
 * rights paragraph. Everything comes from creator_home (authenticated, own).
 */
export default async function CreatorPage() {
  const { ctx, supabase, studioName, logoUrl, preset, accent, openOffers, memberName, avatarUrl } = await memberScreen();
  const { data } = await supabase.rpc("creator_home", { p_studio_id: ctx.studioId });
  const home = (data ?? { campaigns: [] }) as unknown as Home;
  // Decision 134 (b): signed links for the creator's own screenshots (storage
  // RLS lets a creator read only their own folder).
  const paths = home.campaigns.flatMap((c) => [
    ...(c.progress?.post?.uploads ?? []), ...(c.progress?.insights?.uploads ?? [])].map((u) => u.path));
  const thumbs: Record<string, string> = {};
  if (paths.length) {
    const { data: signed } = await supabase.storage.from("creator-uploads").createSignedUrls(paths, 3600);
    for (const s of signed ?? []) if (s.path && s.signedUrl) thumbs[s.path] = s.signedUrl;
  }
  const tz = home.timezone ?? ctx.timeZone;
  const h12 = (home.time_format ?? ctx.timeFormat) === "12h";
  const when = (iso: string) => new Intl.DateTimeFormat("en-GB", {
    timeZone: tz, weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", hour12: h12,
  }).format(new Date(iso)).replace(/\b(am|pm)\b/, (m) => m.toUpperCase());

  return (
    <MemberShell openOffers={openOffers} memberName={memberName} avatarUrl={avatarUrl}
                 studioName={studioName} logoUrl={logoUrl} preset={preset} accent={accent}
                 title="Creator Collab">
      {home.campaigns.length === 0 ? (
        <div className="m-card p-5">
          <p className="m-body text-ink">No Creator Collab invitation on this account.</p>
          <p className="m-sub mt-1 text-ink-2">
            If you were invited, open the link in your invitation email and sign in with the address it was sent to.
          </p>
        </div>
      ) : home.campaigns.map((c) => {
        const view = roundView(c.rounds, home.today);
        const live = c.booking && ["booked", "pending_payment", "waitlisted"].includes(c.booking.status);
        const steps = creatorSteps({ booking: c.booking, posting_days: c.posting_days,
                                     insights_days: c.insights_days, selection_day: c.selection_day,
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
                {live && <CancelSession bookingId={c.booking.id} />}
              </section>
            )}

            {attended && p && (
              <PostSection applicantId={c.applicant_id} studioId={ctx.studioId} campaignId={c.campaign_id}
                           progress={p} thumbs={thumbs} timeZone={tz} />
            )}
            {attended && p && postIn && (
              <InsightsSection applicantId={c.applicant_id} studioId={ctx.studioId} campaignId={c.campaign_id}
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
    </MemberShell>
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
