import { notFound } from "next/navigation";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, NavLink, SectionLabel } from "@/components/ui";
import { dayMonth, monthName } from "@/lib/creator";
import { CapForm, StatusButtons } from "./round-controls";
import ImportCard from "./import-card";
import ApplicantTable, { type ApplicantRow } from "./applicant-table";
import SettingsForm, { type Campaign } from "./settings-form";

export const dynamic = "force-dynamic";

type Round = { month: string; cap: number; taken: number; selection_date: string };
type Overview = {
  campaign: Campaign; timezone: string; today: string;
  round: Round; next_round: Round;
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
export default async function CreatorCampaign({ params }: { params: { id: string } }) {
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
        Attendance comes from the roster check-in. Post in and insights in count submissions; scores arrive with Build C.
      </p>

      <SectionLabel>Import applicants</SectionLabel>
      <ImportCard campaignId={c.id} />

      <SectionLabel>Applicants</SectionLabel>
      <ApplicantTable campaignId={c.id} rows={o.applicants} timeZone={o.timezone} thumbs={thumbs} />

      <SectionLabel>Settings</SectionLabel>
      <SettingsForm campaign={c}
        staff={(staff ?? []).map((s) => ({ user_id: s.user_id as string, email: s.email, role: s.role }))}
        promos={(promos ?? []).map((p) => ({ id: p.id, code: p.code, status: p.status }))} />
    </AppShell>
  );
}
