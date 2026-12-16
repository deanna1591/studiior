import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied } from "@/components/ui";
import PushScreen, { type HistoryRow } from "./push-screen";
import type { Preview } from "./actions";
import { FALLBACK_NOTE, type Fallback } from "@/lib/action-drafts";

export const dynamic = "force-dynamic";

/**
 * Decision 135: studio push broadcasts. Owner or manager. Write a short push,
 * pick one audience (live count), see it on a phone, send now or schedule
 * (quiet hours 21:00 to 08:00 move it to 08:00), confirm on one sheet. The
 * history below shows each broadcast's numbers. Every rule is in the database.
 */
export default async function PushBroadcastsScreen({
  searchParams = {},
}: { searchParams?: { title?: string; body?: string; link?: string; by?: string } }) {
  const screen = await staffScreen("/campaigns/push");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Push"><Denied what="pushes" role={ctx.role} /></AppShell>;
  }

  const [{ data: studio }, { data: plans }, { data: audiences }, { data: history }, { data: first }] = await Promise.all([
    supabase.from("studios").select("name, timezone, slug").eq("id", ctx.studioId).maybeSingle(),
    supabase.from("membership_plans").select("id, name, visibility, status")
      .eq("studio_id", ctx.studioId).eq("status", "active").order("sort_order", { ascending: true }),
    supabase.from("campaign_audiences").select("id, name, status")
      .eq("studio_id", ctx.studioId).order("priority", { ascending: true }),
    supabase.rpc("push_broadcast_history", { p_studio_id: ctx.studioId }),
    supabase.rpc("push_broadcast_preview", { p_studio_id: ctx.studioId, p_audience: { kind: "everyone" } }),
  ]);

  const allPlans = (plans ?? []).map((p) => ({ id: p.id, name: p.name, onSale: p.visibility === "public" }));

  return (
    <AppShell {...shell} title="Push">
      <PushScreen
        studioName={studio?.name ?? "Your studio"}
        slug={studio?.slug ?? ""}
        timeZone={studio?.timezone ?? "UTC"}
        plans={allPlans}
        audiences={(audiences ?? []).map((a) => ({ id: a.id, name: a.name }))}
        history={(history ?? []) as HistoryRow[]}
        initial={first as unknown as Preview | null}
        prefill={searchParams.title || searchParams.body ? {
          title: String(searchParams.title ?? "").slice(0, 200),
          body: String(searchParams.body ?? "").slice(0, 600),
          link: ["home", "book", "plan", "buy", "shop", "messages"].includes(String(searchParams.link)) ? String(searchParams.link) : "home",
          note: searchParams.by === "ai" ? "Drafted by AI. Read it through before you send it." : FALLBACK_NOTE[searchParams.by as Fallback] ?? null,
        } : null}
      />
    </AppShell>
  );
}
