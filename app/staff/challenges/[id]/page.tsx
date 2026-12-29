import Link from "next/link";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, Empty, SectionLabel } from "@/components/ui";
import { publishChallenge } from "../actions";
import ChallengeCover from "../cover";
import { RewardPanel, RewardAction } from "../reward";
import { studioToday } from "@/lib/dashboard";
import { rewardSummary, staffRewardStatus } from "@/lib/challenge-reward";

export const dynamic = "force-dynamic";

type Participant = { member_id: string; name: string; progress: number; goal: number;
  completed_at: string | null; rank: number | null;
  reward_status: string | null; reward_given_at: string | null };
type Overview = {
  id: string; title: string; description: string | null; type: string; goal_value: number;
  status: string; starts_on: string; ends_on: string; join_deadline: string;
  leaderboard_enabled: boolean; reward_description: string | null; participants: Participant[];
  cover_image_url: string | null; cover_focus_x: number; cover_focus_y: number;
  reward_kind: string; reward_classes: number; reward_first_day: string | null;
  reward_last_day: string | null; reward_locked: boolean;
};

const addDays = (iso: string, n: number) => {
  const d = new Date(`${iso}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};

export default async function ChallengeOverview({
  params, searchParams,
}: {
  params: { id: string }; searchParams?: { show?: string; reward_error?: string };
}) {
  const screen = await staffScreen("/challenges");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Challenge"><Denied what="Challenges" role={ctx.role} /></AppShell>;
  }

  const { data } = await supabase.rpc("challenge_overview", { p_challenge_id: params.id });
  const c = data as Overview | null;
  if (!c) return <AppShell {...shell} title="Challenge"><Empty>Challenge not found.</Empty></AppShell>;

  const done = c.participants.filter((p) => p.completed_at).length;

  // Decision 153: the automatic reward, the "Completed" filter and each
  // finisher's reward status.
  const free = c.reward_kind === "free_class";
  const today = studioToday(ctx.timeZone);
  const early = free && !!c.reward_first_day && today < c.reward_first_day;
  const pastLast = free && !!c.reward_last_day && today > c.reward_last_day;
  const onlyDone = searchParams?.show === "completed";
  const shown = onlyDone ? c.participants.filter((p) => p.completed_at || p.reward_status) : c.participants;
  const summary = free ? rewardSummary({ kind: "free_class", classes: c.reward_classes,
    first_day: c.reward_first_day, last_day: c.reward_last_day }) : null;

  return (
    <AppShell {...shell} title={c.title}>
      <Link href="/challenges" className="mb-3 inline-block text-[13px] text-ink-2 underline underline-offset-4">
        ← All challenges
      </Link>

      <div className="s-card mb-4 p-4">
        <div className="flex items-start justify-between gap-3">
          <div>
            <p className="text-[13px] text-ink-2">
              {c.type === "streak" ? `${c.goal_value} weeks in a row` : `${c.goal_value} classes`}
              {" · "}{c.starts_on} → {c.ends_on} · join by {c.join_deadline}
            </p>
            {c.reward_description && <p className="mt-1 text-[13px] text-ink">Reward: {c.reward_description}</p>}
            {summary && (
              <p className="mt-1 text-[13px] text-ink">Given automatically: {summary}.</p>
            )}
            <p className="mt-1 text-[12px] text-ink-3">
              {c.leaderboard_enabled ? "Leaderboard on" : "Leaderboard off"}
            </p>
          </div>
          <span className="s-tag">{c.status}</span>
        </div>

        {c.status === "draft" && (
          <form action={publishChallenge} className="mt-3">
            <input type="hidden" name="challenge_id" value={c.id} />
            <button className="rounded-full bg-ink px-4 py-2 text-[13px] font-semibold text-surface">
              Publish
            </button>
            <span className="ml-2 text-[12px] text-ink-3">
              Members can see and join it, and everyone is emailed the invite.
            </span>
          </form>
        )}
      </div>

      <section className="mb-6">
        <SectionLabel>Cover photo</SectionLabel>
        <div className="mt-2">
          <ChallengeCover challengeId={c.id} coverUrl={c.cover_image_url}
                          focusX={c.cover_focus_x} focusY={c.cover_focus_y} />
        </div>
      </section>

      {c.status !== "archived" && (
        <section className="mb-6">
          <SectionLabel>Automatic reward</SectionLabel>
          <div className="s-card mt-2 p-4">
            <RewardPanel challengeId={c.id} kind={c.reward_kind} classes={c.reward_classes}
                         firstDay={c.reward_first_day} lastDay={c.reward_last_day} locked={c.reward_locked}
                         suggestFirst={addDays(c.ends_on, 1)} suggestLast={addDays(c.ends_on, 28)}
                         startError={searchParams?.reward_error ?? null} />
          </div>
        </section>
      )}

      <div className="mb-2 flex flex-wrap items-center justify-between gap-x-4 gap-y-2">
        <p className="text-[13px] text-ink-2">
          <span className="num font-semibold text-ink">{c.participants.length}</span> joined
          {" · "}<span className="num font-semibold text-ink">{done}</span> completed
        </p>
        <div className="flex flex-wrap items-center gap-2">
          <Link href={`/challenges/${c.id}`} aria-current={!onlyDone ? "page" : undefined}
                className={`rounded-full border px-3 py-1.5 text-[12px] font-semibold ${!onlyDone ? "border-ink bg-ink text-surface" : "border-line-2 text-ink-2"}`}>
            All
          </Link>
          <Link href={`/challenges/${c.id}?show=completed`} aria-current={onlyDone ? "page" : undefined}
                className={`rounded-full border px-3 py-1.5 text-[12px] font-semibold ${onlyDone ? "border-ink bg-ink text-surface" : "border-line-2 text-ink-2"}`}>
            Completed
          </Link>
          <a href={`/challenges/${c.id}/export`}
             className="rounded-full border border-line-2 px-3 py-1.5 text-[12px] font-semibold text-ink">
            Export finishers
          </a>
        </div>
      </div>

      {c.participants.length === 0 ? (
        <Empty>Nobody has joined yet.</Empty>
      ) : shown.length === 0 ? (
        <Empty>Nobody has completed it yet.</Empty>
      ) : (
        <ul className="s-card divide-y divide-line overflow-hidden">
          {shown.map((p) => {
            const rs = staffRewardStatus(p.reward_status);
            const canGive = free && !pastLast && (!p.reward_status || p.reward_status === "waiting" || p.reward_status === "taken_back");
            const canTake = p.reward_status === "given";
            return (
              <li key={p.member_id} className="px-4 py-3">
                <div className="flex items-center justify-between gap-3">
                  <span className="flex min-w-0 items-center gap-2">
                    {c.leaderboard_enabled && p.rank && (
                      <span className="num w-6 text-[12px] text-ink-3">#{p.rank}</span>
                    )}
                    <span className="truncate text-[14px] text-ink">{p.name}</span>
                  </span>
                  <span className="flex shrink-0 items-center gap-3">
                    <span className="num text-[13px] text-ink-2">{p.progress} / {p.goal}</span>
                    {p.completed_at
                      ? <span className="s-tag" style={{ background: "var(--lime-tint)" }}>done</span>
                      : <span className="text-[12px] text-ink-3">in progress</span>}
                  </span>
                </div>
                {(rs || canGive || canTake) && (
                  <div className="mt-1.5 flex flex-wrap items-center gap-x-3 gap-y-1">
                    {rs && <span className="text-[12px] text-ink-2">{rs}</span>}
                    {canGive && <RewardAction challengeId={c.id} memberId={p.member_id} what="give" early={early} />}
                    {canTake && <RewardAction challengeId={c.id} memberId={p.member_id} what="take_back" early={false} />}
                  </div>
                )}
              </li>
            );
          })}
        </ul>
      )}
    </AppShell>
  );
}
