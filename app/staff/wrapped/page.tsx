import { staffScreen } from "@/lib/screen";
import { isManagerUp } from "@/lib/auth";
import { AppShell, Denied, Empty, Notice } from "@/components/ui";
import PreviewPicker, { type PickerMember } from "./picker";

export const dynamic = "force-dynamic";

type Season = { id: string; name: string; status: string; starts_on: string; ends_on: string };

const STATUS: Record<string, string> = {
  draft: "Draft. No member can see it yet.",
  published: "Published. Eligible members can see it.",
  paused: "Paused. No member can see it.",
};

/**
 * Decision 152, build 2 — WRAPPED PREVIEW. Owners and managers only.
 *
 * Pick any eligible member and open their Wrapped exactly as they would see
 * it, whatever the season's status. While a season is a draft this is the only
 * way to look at it. The list and the card are both guarded in the database
 * (wrapped_eligible_members, wrapped_preview): the check below only decides
 * what this page says to someone who is not allowed.
 */
export default async function WrappedPreviewPage({ searchParams }: { searchParams: { season?: string } }) {
  const screen = await staffScreen("/wrapped");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;

  if (!isManagerUp(ctx.role)) {
    return (
      <AppShell {...shell} title="Wrapped preview">
        <Denied what="The Wrapped preview" role={ctx.role} />
      </AppShell>
    );
  }

  const { data: seasonRows } = await supabase
    .from("wrapped_seasons")
    .select("id, name, status, starts_on, ends_on")
    .eq("studio_id", ctx.studioId)
    .order("ends_on", { ascending: false }).order("id");
  const seasons = (seasonRows ?? []) as Season[];
  const season = seasons.find((s) => s.id === searchParams.season) ?? seasons[0] ?? null;

  if (!season) {
    return (
      <AppShell {...shell} title="Wrapped preview">
        <Empty>There is no Wrapped season yet.</Empty>
      </AppShell>
    );
  }

  const { data, error } = await supabase.rpc("wrapped_eligible_members", { p_season_id: season.id });
  const members = (Array.isArray(data) ? data : []) as unknown as PickerMember[];

  return (
    <AppShell {...shell} title="Wrapped preview">
      {error && <Notice kind="error">We could not load the list. Please refresh.</Notice>}
      <p className="mb-1 text-[15px] font-semibold leading-[22px] text-ink" data-testid="wrapped-season-name">{season.name}</p>
      <p className="mb-4 max-w-2xl text-[13px] leading-[20px] text-ink-2" data-testid="wrapped-season-status">
        {STATUS[season.status] ?? season.status} Pick a member to open their Wrapped exactly as they would see it.
        Only owners and managers can open this page.
      </p>
      {seasons.length > 1 && (
        <p className="mb-4 flex flex-wrap gap-2 text-[13px]">
          {seasons.map((s) => (
            <a key={s.id} href={`/wrapped?season=${s.id}`}
               className={`rounded-full border px-3 py-1 ${s.id === season.id ? "border-ink text-ink" : "border-line text-ink-2"}`}>
              {s.name}
            </a>
          ))}
        </p>
      )}
      {members.length === 0 && !error
        ? <Empty>No member is eligible yet. A member needs 1 checked-in class in the season.</Empty>
        : <PreviewPicker seasonId={season.id} members={members} />}
    </AppShell>
  );
}
