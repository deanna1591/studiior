import { staffScreen } from "@/lib/screen";
import { isManagerUp } from "@/lib/auth";
import { AppShell, Denied, Empty, NavLink, Notice, SectionLabel } from "@/components/ui";
import { WRAPPED_COPY } from "@/lib/wrapped-copy";
import { shortDate } from "@/lib/wrapped-slides";
import PreviewPicker, { type PickerMember } from "./picker";
import StatusPanel, { type StatusCounts } from "./status-panel";
import CoachPanel, { type CoachAdmin } from "./coach-panel";
import { SettingsForms, FontForm, type AdminPlan, type AdminSeason } from "./settings-forms";

export const dynamic = "force-dynamic";

type Season = { id: string; name: string; status: string; starts_on: string; ends_on: string };
type Admin = {
  season: AdminSeason & { name: string; starts_on: string; ends_on: string; status: string; published_at: string | null };
  before_end: boolean; is_owner: boolean; counts: StatusCounts; plans: AdminPlan[];
  font: { regular: string | null; italic: string | null } | null;
  instagram: string | null; test_email: string | null;
};

const STATUS: Record<string, { word: string; line: string }> = {
  draft: { word: "Draft", line: "No member can see it yet." },
  published: { word: "Published", line: "Eligible members can see it." },
  paused: { word: "Paused", line: "No member can see it." },
};

const fullDate = (iso: string) => `${shortDate(iso)} ${String(iso).slice(0, 4)}`;

/**
 * Decision 152, build 4 — WRAPPED, the staff page. Owners and managers only.
 *
 * The season's name, dates and status, how many members and coaches have a
 * Wrapped, Publish, Pause and Resume, the test email, the preview (pick any
 * eligible member and open their Wrapped exactly as they would see it), and
 * the settings. Everything is guarded in the database (wrapped_admin and each
 * write refuse anyone else with PT403): the check below only decides what this
 * page says to someone who is not allowed.
 */
export default async function WrappedPage({ searchParams }: { searchParams: { season?: string } }) {
  const screen = await staffScreen("/wrapped");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  if (!isManagerUp(ctx.role)) {
    return (
      <AppShell {...shell} title="Wrapped">
        <Denied what="Wrapped" role={ctx.role} />
      </AppShell>
    );
  }

  const { data: seasonRows } = await supabase
    .from("wrapped_seasons")
    .select("id, name, status, starts_on, ends_on")
    .eq("studio_id", ctx.studioId)
    .order("ends_on", { ascending: false }).order("id");
  const seasons = (seasonRows ?? []) as Season[];
  const picked = seasons.find((s) => s.id === searchParams.season) ?? seasons[0] ?? null;

  if (!picked) {
    return (
      <AppShell {...shell} title="Wrapped">
        <Empty>There is no Wrapped season yet.</Empty>
      </AppShell>
    );
  }

  const [{ data: adminData, error: adminError }, { data: memberData, error: listError }, { data: coachData, error: coachError }] = await Promise.all([
    supabase.rpc("wrapped_admin", { p_season_id: picked.id }),
    supabase.rpc("wrapped_eligible_members", { p_season_id: picked.id }),
    // Build 6: the coach version's own state, counts and coaches.
    supabase.rpc("wrapped_coach_admin", { p_season_id: picked.id }),
  ]);
  const coachAdmin = (coachData ?? null) as unknown as CoachAdmin | null;
  const admin = (adminData ?? null) as unknown as Admin | null;
  const members = (Array.isArray(memberData) ? memberData : []) as unknown as PickerMember[];

  if (!admin) {
    return (
      <AppShell {...shell} title="Wrapped">
        <Notice kind="error">We could not load Wrapped{adminError ? `: ${adminError.message}` : ""}. Please refresh.</Notice>
      </AppShell>
    );
  }

  const s = admin.season;
  const st = STATUS[s.status] ?? { word: s.status, line: "" };
  const c = admin.counts;
  const told = s.status !== "draft"
    ? ` Told so far: ${c.emailed} by email, ${c.pushed} by push${c.held ? `, ${c.held} held` : ""}.`
    : "";

  return (
    <AppShell {...shell} title="Wrapped">
      <p className="mb-1 text-[17px] font-semibold leading-[24px] text-ink" data-testid="wrapped-season-name">{s.name}</p>
      <p className="mb-1 text-[13px] leading-[20px] text-ink-2" data-testid="wrapped-season-dates">
        {fullDate(s.starts_on)} to {fullDate(s.ends_on)}
      </p>
      <p className="mb-1 text-[13px] leading-[20px] text-ink-2" data-testid="wrapped-season-status">
        <b className="text-ink">{st.word}.</b> {st.line}{told}
      </p>
      <p className="mb-4 text-[13px] leading-[20px] text-ink-2" data-testid="wrapped-season-counts">
        <b className="text-ink">{c.members}</b> eligible {c.members === 1 ? "member" : "members"} and{" "}
        <b className="text-ink">{c.coaches}</b> eligible {c.coaches === 1 ? "coach" : "coaches"}.
        A member is eligible with 1 or more checked-in classes in the season. Staff logins and test accounts are left out.
        Only owners and managers can open this page.
      </p>
      {seasons.length > 1 && (
        <p className="mb-4 flex flex-wrap gap-2 text-[13px]">
          {seasons.map((x) => (
            <a key={x.id} href={`/wrapped?season=${x.id}`}
               className={`rounded-full border px-3 py-1 ${x.id === s.id ? "border-ink text-ink" : "border-line text-ink-2"}`}>
              {x.name}
            </a>
          ))}
        </p>
      )}

      <StatusPanel seasonId={s.id} seasonName={s.name} status={s.status} endsLabel={fullDate(s.ends_on)}
                   beforeEnd={admin.before_end} isOwner={admin.is_owner} counts={c} testEmail={admin.test_email} />

      <div className="mt-8">
        <SectionLabel>Preview</SectionLabel>
        <p className="mb-3 mt-1 max-w-2xl text-[13px] leading-[20px] text-ink-2">
          Pick a member to open their Wrapped exactly as they would see it, whatever the status. Nothing is booked, bought or started from a preview. "Preview the email" shows the email that member would receive, without sending it.
        </p>
        {listError && <Notice kind="error">We could not load the list. Please refresh.</Notice>}
        {members.length === 0 && !listError
          ? <Empty>No member is eligible yet. A member needs 1 checked-in class in the season.</Empty>
          : <PreviewPicker seasonId={s.id} members={members} />}
      </div>

      <div className="mt-8">
        <SectionLabel>Coaches</SectionLabel>
        <div className="mt-1">
          {coachAdmin
            ? <CoachPanel seasonId={s.id} seasonName={s.name} endsLabel={fullDate(s.ends_on)} admin={coachAdmin} />
            : <Notice kind="error">We could not load the coach version{coachError ? `: ${coachError.message}` : ""}. Please refresh.</Notice>}
        </div>
      </div>

      <div className="mt-8">
        <SectionLabel>Email and push wording</SectionLabel>
        <p className="mt-1 max-w-2xl text-[13px] leading-[20px] text-ink-2">
          The emails and the push sent on Publish are templates you can edit:{" "}
          <NavLink href="/settings/templates/wrapped_ready">the email</NavLink>,{" "}
          <NavLink href="/settings/templates/wrapped_ready_first">the email for a member with exactly 1 class</NavLink> and{" "}
          <NavLink href="/settings/templates/wrapped_ready_push">the push</NavLink>.
        </p>
      </div>

      <div className="mt-8">
        <SectionLabel>Settings</SectionLabel>
        <p className="mb-3 mt-1 max-w-2xl text-[13px] leading-[20px] text-ink-2">
          Each box saves on its own and is recorded with who changed it.
        </p>
        <SettingsForms season={s} plans={admin.plans}
                       defaultThanks={WRAPPED_COPY.thanks.body} defaultFrom={WRAPPED_COPY.thanks.from} />
      </div>

      <div className="mt-4"><FontForm font={admin.font} /></div>

      <div className="mt-8 max-w-2xl">
        <SectionLabel>Set elsewhere</SectionLabel>
        <p className="mt-1 text-[13px] leading-[20px] text-ink-2" data-testid="wrapped-instagram">
          Instagram handle: <b className="text-ink">{admin.instagram ? `@${admin.instagram.replace(/^@/, "")}` : "not set"}</b>.{" "}
          <NavLink href="/branding">Edit it in Branding</NavLink>
        </p>
        <p className="mt-1 text-[13px] leading-[20px] text-ink-2">
          Burn rate: on each class type. <NavLink href="/class-types">Class types</NavLink>
        </p>
        <p className="mt-1 text-[13px] leading-[20px] text-ink-2">
          Coach posters and Pink or Silver: on each coach&rsquo;s profile. <NavLink href="/instructors">Instructors</NavLink>
        </p>
      </div>
    </AppShell>
  );
}
