import Link from "next/link";
import { isManagerUp } from "@/lib/auth";
import { staffScreen } from "@/lib/screen";
import { AppShell, Denied } from "@/components/ui";
import EndingList, { type EndingRow } from "./list";

export const dynamic = "force-dynamic";

/** Decision 149 (b): the members whose plan ends in the next 30 days. "Do it now" on the plans-ending action opens this. */
export default async function PlansEnding() {
  const screen = await staffScreen("/retention");
  if (screen.gate) return screen.gate;
  const { ctx, supabase, shell } = screen;
  if (!isManagerUp(ctx.role)) {
    return <AppShell {...shell} title="Plans ending soon"><Denied what="retention" role={ctx.role} /></AppShell>;
  }
  const { data, error } = await supabase.rpc("plans_ending", { p_studio_id: ctx.studioId });
  const rows = (data as unknown as { rows: EndingRow[] } | null)?.rows ?? [];
  return (
    <AppShell {...shell} title="Plans ending soon">
      <Link href="/retention" className="mb-3 inline-block text-[13px] text-ink-2 underline underline-offset-4">← Retention</Link>
      <p className="mb-5 max-w-2xl text-[13px] leading-[20px] text-ink-2">
        Members whose plan ends in the next 30 days, earliest first. Tick the ones to email, or copy a WhatsApp message for each.
      </p>
      {error ? <p className="text-[13px] text-coral" role="alert">The list did not load. Refresh the page.</p>
        : rows.length === 0 ? <p className="text-[13px] text-ink-2">No plan ends in the next 30 days.</p>
        : <EndingList rows={rows} studioName={ctx.studioName} />}
    </AppShell>
  );
}
