import Link from "next/link";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, Empty } from "@/components/ui";
import StaffAddSection from "./staff-add-section";
import NewCampaignForm from "./new-campaign";

export const dynamic = "force-dynamic";

const STATUS: Record<string, string> = { open: "Open", paused: "Paused", closed: "Closed" };

/**
 * Decision 134: Staff → Creators. The studio's Creator Collab campaigns and a
 * form to start one. Manager-up (the table policy and every function agree).
 */
export default async function Creators() {
  const screen = await staffScreen("/creators");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  // Decision 134 (o): front desk adds a creator's post or insights, nothing else here.
  if (ctx.role === "front_desk") {
    return (
      <AppShell {...shell} title="Creators">
        <h1 className="text-head mb-1">Creators</h1>
        <p className="text-sub mb-5 text-ink-2">Creators who attended and owe a post or insights. Add it here when they send it to the studio.</p>
        <StaffAddSection studioId={ctx.studioId} />
      </AppShell>
    );
  }
  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Creators"><Denied what="Creator Collab" role={ctx.role} /></AppShell>;
  }

  const { data: rows } = await supabase
    .from("creator_campaigns")
    .select("id, name, status, monthly_cap, created_at")
    .eq("studio_id", ctx.studioId)
    .order("created_at", { ascending: false });
  const { data: counts } = await supabase
    .from("creator_applicants")
    .select("campaign_id, invited_at")
    .eq("studio_id", ctx.studioId);
  const n = (id: string) => (counts ?? []).filter((c) => c.campaign_id === id);

  return (
    <AppShell {...shell} title="Creators">
      <h1 className="text-head mb-1">Creators</h1>
      <p className="text-sub mb-5 text-ink-2">
        Creator Collab: invite content creators to a free class, in monthly rounds, and pick winners
        each month. Creator sessions are hidden from members and the public timetable.
      </p>
      <NewCampaignForm />
      {(rows ?? []).length === 0 ? (
        <Empty>No campaigns yet. Start one above, then import your applicants.</Empty>
      ) : (
        <ul className="mt-5 divide-y divide-line border-y border-line">
          {(rows ?? []).map((c) => (
            <li key={c.id}>
              <Link href={`/creators/${c.id}`} className="flex items-center justify-between gap-3 py-3 hover:bg-paper">
                <span>
                  <span className="block text-[14px] font-medium text-ink">{c.name}</span>
                  <span className="block text-[12px] text-ink-3">
                    {n(c.id).length} applied · {n(c.id).filter((x) => x.invited_at).length} invited · {c.monthly_cap} seats a month
                  </span>
                </span>
                <span className="text-[12px] font-medium text-ink-2">{STATUS[c.status] ?? c.status}</span>
              </Link>
            </li>
          ))}
        </ul>
      )}
      <div className="mt-6"><StaffAddSection studioId={ctx.studioId} /></div>
    </AppShell>
  );
}
