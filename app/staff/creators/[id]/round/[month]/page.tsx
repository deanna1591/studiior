import { notFound } from "next/navigation";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, NavLink } from "@/components/ui";
import { dayMonth, monthName } from "@/lib/creator";
import type { LeaderboardRow } from "@/lib/creator-status";
import RoundBoard, { type Board } from "./round-board";
import RoundRemind from "./round-remind";
import StaffAddSection from "../../../staff-add-section";
import type { RemindStateRow } from "@/lib/creator-remind";

export const dynamic = "force-dynamic";

/**
 * Decision 134 (c): one round of a campaign. The leaderboard (creators with
 * insights in, sorted with the not-scored first), "Not eligible yet" below the
 * line, the winners once confirmed with their prize and Reels, and who moved
 * on. Owner or manager only; scores and notes never reach a creator.
 */
export default async function CreatorRound({ params }: { params: { id: string; month: string } }) {
  const screen = await staffScreen("/creators");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (ctx.role !== "front_desk" && !isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Creators"><Denied what="Creator Collab" role={ctx.role} /></AppShell>;
  }
  if (!/^\d{4}-(0[1-9]|1[0-2])$/.test(params.month)) notFound();
  const add = <StaffAddSection studioId={ctx.studioId} campaignId={params.id} month={params.month} />;
  // Decision 134 (o): front desk sees who they can add for in this round, and no board.
  if (ctx.role === "front_desk") {
    const title = `${monthName(`${params.month}-01`)} round`;
    return (
      <AppShell {...shell} title={title} actions={<NavLink href="/creators">Creators</NavLink>}>
        <h1 className="text-head mb-4">{title}</h1>
        {add}
      </AppShell>
    );
  }
  const [{ data, error }, remindQ] = await Promise.all([
    supabase.rpc("creator_leaderboard", { p_campaign_id: params.id, p_round: `${params.month}-01` }),
    // Step 69b: who in this round owes something, and when they were last reminded.
    supabase.rpc("creator_reminder_state", { p_campaign_id: params.id }),
  ]);
  if (error || !data) notFound();
  const b = data as unknown as Board & { rows: LeaderboardRow[] };
  const r = b.round;
  const state = r.closed_at
    ? `Closed ${dayMonth(new Intl.DateTimeFormat("en-CA", { timeZone: b.timezone }).format(new Date(r.closed_at)))}. A closed round is not reopened.`
    : r.can_confirm ? `Winners can be chosen now, up to ${b.campaign.winners_per_round}.`
    : `Winners can be chosen from ${dayMonth(r.selection_date)}.`;

  return (
    <AppShell {...shell} title={`${monthName(r.month)} round`}
              actions={<NavLink href={`/creators/${params.id}`}>{b.campaign.name}</NavLink>}>
      <div className="mb-4">
        <h1 className="text-head">{monthName(r.month)} round</h1>
        <p className="text-sub text-ink-2">{b.campaign.name} · {state}</p>
        <p className="mt-0.5 text-[12.5px] text-ink-3">
          Each winner gets {b.campaign.prize_classes} classes, valid {b.campaign.prize_validity_days} days, and posts one
          Reel within {b.campaign.posting_days} days of each visit. Everyone else here moves to {monthName(r.next_round)}.
        </p>
      </div>
      <RoundRemind campaignId={params.id} roundRows={b.rows} timeZone={b.timezone}
        state={(remindQ.data as unknown as { rows: RemindStateRow[] } | null) ?? null} />
      {add}
      <RoundBoard board={b} rows={b.rows} campaignId={params.id} />
    </AppShell>
  );
}
