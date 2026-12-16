import Link from "next/link";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied, SectionLabel } from "@/components/ui";
import CodesClient, { type BatchRow } from "./codes-client";
import type { CodeDraft } from "@/lib/action-drafts";

export const dynamic = "force-dynamic";

/**
 * Decision 120: Settings → Promotions → Discount codes. Manager-up. A batch of
 * unique single-use codes, or one shared code with a maximum number of uses.
 */
export default async function DiscountCodes({ searchParams }: { searchParams?: { action?: string } }) {
  const screen = await staffScreen("/settings");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Discount codes"><Denied what="discount codes" role={ctx.role} /></AppShell>;
  }
  const [{ data: list }, { data: plans }, { data: ss }, { data: products }, { data: act }, { data: images }] = await Promise.all([
    supabase.rpc("discount_code_batches_list", { p_studio_id: ctx.studioId }),
    supabase.from("membership_plans").select("id, name").eq("studio_id", ctx.studioId)
      .eq("status", "active").order("sort_order"),
    supabase.from("studio_settings").select("private_sessions_enabled").eq("studio_id", ctx.studioId).maybeSingle(),
    // Decision 120(b): shop items can take a code too.
    supabase.from("products").select("id, name").eq("studio_id", ctx.studioId).eq("status", "active").order("name"),
    // Decision 149: "Do it now" opens the form filled in. Nothing exists until Create is pressed.
    /^[0-9a-f-]{36}$/.test(searchParams?.action ?? "") ? supabase.rpc("owner_action_get", { p_id: searchParams!.action! }) : Promise.resolve({ data: null }),
    // Decision 149 (b): which shared codes have a picture, for "Add image" or "Change image".
    supabase.from("discount_code_batches").select("id").eq("studio_id", ctx.studioId).not("image_url", "is", null),
  ]);
  const withImage = new Set((images ?? []).map((b) => b.id));
  const action = act as unknown as { studio_id: string; do_it: { kind?: string }; draft: CodeDraft | null } | null;
  const prefill = action?.studio_id === ctx.studioId && action.do_it?.kind === "code" ? action.draft : null;
  const today = new Intl.DateTimeFormat("en-CA", { timeZone: ctx.timeZone }).format(new Date());
  return (
    <AppShell {...shell} title="Discount codes">
      <Link href="/settings/promotions" className="mb-3 inline-block text-[13px] text-ink-2 underline underline-offset-4">← Promotions</Link>
      <SectionLabel>Discount codes</SectionLabel>
      <p className="mb-4 mt-2 max-w-2xl text-[13px] leading-[19px] text-ink-2">
        A percent off chosen plans, class packs, memberships, private sessions and shop items, entered at
        checkout. Up to 100% off. Never on gift cards or the reservation fee. When a promotion is running, the buyer
        pays the lower of the two, never both.
      </p>
      <CodesClient rows={((list ?? []) as BatchRow[]).map((r) => ({ ...r, has_image: withImage.has(r.id) }))} plans={(plans ?? []) as { id: string; name: string }[]}
                   products={(products ?? []) as { id: string; name: string }[]}
                   privateEnabled={!!ss?.private_sessions_enabled} today={today} prefill={prefill} />
    </AppShell>
  );
}
