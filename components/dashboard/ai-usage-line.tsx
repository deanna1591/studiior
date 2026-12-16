import Link from "next/link";
import type { createClient } from "@/lib/supabase/server";
import { usageLine, type AiUsage } from "@/lib/ai-usage";

/**
 * Decision 150: what AI has cost this month, for owner and manager. With
 * `pausedOnly` it says nothing until the cap is reached, then why the wording
 * on this page is the app's own.
 */
export default async function AiUsageLine({ supabase, studioId, pausedOnly = false }: {
  supabase: ReturnType<typeof createClient>; studioId: string; pausedOnly?: boolean;
}) {
  const { data } = await supabase.rpc("ai_usage", { p_studio_id: studioId });
  const u = data as unknown as AiUsage | null;
  const line = usageLine(u);
  if (!u || !line || (pausedOnly && !line.paused)) return null;
  return (
    <div className={pausedOnly ? "mb-4" : "mt-6 border-t border-line pt-3"} data-testid="ai-usage">
      <p className="text-[12px] leading-[18px] text-ink-2">
        <span className="num">{line.text}</span>
        {u.can_change && (
          <>
            {" "}
            <Link href="/settings/communications#ai-cap"
              className="text-lime-text underline underline-offset-4 hover:text-lime-text2">Change the cap</Link>
          </>
        )}
      </p>
      {line.note && <p className="mt-0.5 text-[12px] leading-[18px] text-ink">{line.note}</p>}
    </div>
  );
}
