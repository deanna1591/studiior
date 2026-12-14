import Link from "next/link";
import { notFound } from "next/navigation";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, NavLink, SectionLabel } from "@/components/ui";
import { dayMonth, monthName, roundsSinceStart } from "@/lib/creator";
import { CapForm, StatusButtons } from "./round-controls";
import ImportCard from "./import-card";
import AddCreator from "./add-creator";
import ApplicantTable, { type ApplicantRow, type RemindState } from "./applicant-table";
import type { History } from "./outreach";
import type { MessageContext } from "../actions";
import SettingsForm, { type Campaign } from "./settings-form";
import ToastHost from "@/components/staff/toast-host";

export const dynamic = "force-dynamic";

type Round = { month: string; cap: number; taken: number; selection_date: string };
/** Decision 134 (c): a round to judge, or one already judged. */
type Judging = { month: string; selection_date: string; closed_at: string | null; in_round: number; insights_in: number; winners: number };
type Overview = {
  campaign: Campaign; timezone: string; today: string;
  round: Round; next_round: Round; judging: Judging[];
  funnel: Record<string, number>;
  applicants: ApplicantRow[];
};

const FUNNEL: [string, string][] = [
  ["applied", "Applied"], ["invited", "Invited"], ["booked_this_round", "Booked this round"],
  ["attended", "Attended"], ["submitted", "Post in"], ["insights_in", "Insights in"], ["scored", "Scored"],
  ["winners_this_round", "Winners this round"],
];

/**
 * Decision 134: one campaign. The current round (month, cap, seats taken,
 * selection date) and next month's cap, the funnel, the import, the applicant
 * table with bulk actions, and the campaign settings.
 */
export default async function CreatorCampaign({ params, searchParams }: {
  params: { id: string }; searchParams?: { added?: string };
}) {
  const screen = await staffScreen("/creators");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Creators"><Denied what="Creator Collab" role={ctx.role} /></AppShell>;
  }
  const { data, error } = await supabase.rpc("creator_campaign_overview", { p_campaign_id: params.id });
  if (error || !data) notFound();
  const o = data as unknown as Overview;
  const c = o.campaign;
  // Decision 134 (b): signed links for every screenshot (staff of the studio read the bucket).
  const paths = o.applicants.flatMap((a) => [
    ...(a.deliverables?.post?.uploads ?? []), ...(a.deliverables?.insights?.uploads ?? [])].map((u) => u.path));
  const thumbs: Record<string, string> = {};
  if (paths.length) {
    const { data: signed } = await supabase.storage.from("creator-uploads").createSignedUrls(paths, 3600);
    for (const s of signed ?? []) if (s.path && s.signedUrl) thumbs[s.path] = s.signedUrl;
  }

  // Decisions 134 (l) and (m): who owes what and was reminded when, the month an
  // email would talk about, and the drafts and sent emails.
  const [remindQ, contextQ, historyQ] = await Promise.all([
    supabase.rpc("creator_reminder_state", { p_campaign_id: params.id }),
    supabase.rpc("creator_message_context", { p_campaign_id: params.id }),
    supabase.rpc("creator_message_history", { p_campaign_id: params.id }),
  ]);
  const remind = (remindQ.data ?? { rows: [], owing: 0, already_today: 0 }) as unknown as RemindState;
  const context = (contextQ.data ?? { campaign_name: c.name, month: null, month_start: null, months: [], seats_left: 0, sessions: [],
    creator_link: "", post_link: "", insights_link: "", fix_link: "", sends_today: 0 }) as unknown as MessageContext;
  const history = (historyQ.data ?? { drafts: [], sent: [] }) as unknown as History;

  const { data: staff } = await supabase
    .from("studio_staff").select("user_id, email, role, status")
    .eq("studio_id", ctx.studioId).eq("status", "active").not("user_id", "is", null);
  const { data: promos } = await supabase
    .from("promo_codes").select("id, code, status").eq("studio_id", ctx.studioId).order("code");

  const roundCard = (r: Round, label: string) => (
    <div className="rounded border border-line bg-surface px-4 py-3">
      <p className="text-[12px] uppercase tracking-wide text-ink-3">{label}</p>
      <p className="mt-0.5 text-[18px] font-semibold text-ink">{monthName(r.month)}</p>
      <p className="mt-1 text-[13px] text-ink-2">
        <span className="num font-semibold text-ink">{r.taken}</span> of <span className="num">{r.cap}</span> seats taken
        {r.taken >= r.cap && <span className="ml-1 font-medium text-coral">· Full</span>}
      </p>
      <p className="text-[12px] text-ink-3">Winners picked {dayMonth(r.selection_date)}</p>
      <Link href={`/creators/${c.id}/round/${r.month.slice(0, 7)}`} className="mt-1 inline-block text-[12.5px] text-ink underline underline-offset-2">
        Open the {monthName(r.month)} round
      </Link>
      <CapForm campaignId={c.id} month={r.month} cap={r.cap} />
    </div>
  );

  return (
    <AppShell {...shell} title={c.name} actions={<NavLink href="/creators">All campaigns</NavLink>}>
      <div className="mb-4 flex flex-wrap items-start justify-between gap-3">
        <div>
          <h1 className="text-head">{c.name}</h1>
          <p className="text-sub text-ink-2">
            {c.status === "open" ? "Open" : c.status === "paused" ? "Paused: no new invites or bookings" : "Closed"} ·
            {" "}{c.free_classes} free {c.free_classes === 1 ? "class" : "classes"} per creator · times in {o.timezone}
          </p>
        </div>
        <StatusButtons campaignId={c.id} status={c.status} />
      </div>

      <div className="grid gap-3 sm:grid-cols-2">
        {roundCard(o.round, "This round")}
        {roundCard(o.next_round, "Next month (bookable now)")}
      </div>

      {/* Decision 134 (c): each round's own page, newest first. */}
      <SectionLabel>Rounds</SectionLabel>
      <ul className="divide-y divide-line rounded border border-line" data-testid="creator-rounds">
        {roundsSinceStart(o.judging, c.created_at, o.timezone).map((j) => {
          const state = j.closed_at ? `Closed · ${j.winners} ${j.winners === 1 ? "winner" : "winners"}`
            : o.today >= j.selection_date ? "Ready to choose winners" : `Winners picked ${dayMonth(j.selection_date)}`;
          return (
            <li key={j.month} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-[13px]">
              <Link href={`/creators/${c.id}/round/${j.month.slice(0, 7)}`} className="font-medium text-ink underline underline-offset-2">
                {monthName(j.month)} round
              </Link>
              <span className="text-[12.5px] text-ink-2">
                {j.in_round} in the round · {j.insights_in} with insights · <span className={!j.closed_at && o.today >= j.selection_date ? "font-semibold text-ink" : ""}>{state}</span>
              </span>
            </li>
          );
        })}
      </ul>

      <SectionLabel>Funnel</SectionLabel>
      <dl className="grid grid-cols-2 gap-2 sm:grid-cols-4 lg:grid-cols-8">
        {FUNNEL.map(([k, label]) => (
          <div key={k} className="rounded border border-line px-3 py-2">
            <dt className="text-[11.5px] text-ink-3">{label}</dt>
            <dd className="num text-[18px] font-semibold text-ink">{o.funnel[k] ?? 0}</dd>
          </div>
        ))}
      </dl>
      <p className="mt-1 text-[12px] text-ink-3">
        Attendance comes from the roster check-in. Post in and insights in count submissions; scored counts creators scored in their current round.
      </p>

      <SectionLabel>Import applicants</SectionLabel>
      <ImportCard campaignId={c.id} />

      <div id="applicants" className="flex items-end justify-between gap-3">
        <SectionLabel>Applicants</SectionLabel>
        <AddCreator campaignId={c.id} />
      </div>
      <ApplicantTable campaignId={c.id} rows={o.applicants} timeZone={o.timezone} thumbs={thumbs}
                      highlight={searchParams?.added ?? null}
                      remind={remind} context={context} history={history} studioName={shell.studioName ?? c.name} />

      <SectionLabel>Settings</SectionLabel>
      <SettingsForm campaign={c}
        staff={(staff ?? []).map((s) => ({ user_id: s.user_id as string, email: s.email, role: s.role }))}
        promos={(promos ?? []).map((p) => ({ id: p.id, code: p.code, status: p.status }))} />
      <ToastHost />
    </AppShell>
  );
}
