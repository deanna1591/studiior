import type { SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/lib/database.types";
import { aiReady, askAi } from "@/lib/ai-server";
import { parseApiResponse } from "@/lib/ai-draft";
import { draftRequest, readDraft, writtenDraft, type DraftAction, type DraftFor, type DraftKind, type DraftOffer, type Fallback } from "@/lib/action-drafts";
import type { DraftFacts } from "@/lib/draft-style";

/**
 * Decision 149 (a): one draft in the studio's voice, with its offer. Shared by
 * "Do it now" and the Retention groups (106 (b)). The app's own text only when
 * AI is off, capped or broke a rule twice. It saves nothing and sends nothing.
 */
export async function writeDraft<K extends DraftKind>(
  supabase: SupabaseClient<Database>, studioId: string, studioName: string, kind: K, action: DraftAction, offer: DraftOffer | null,
): Promise<{ draft: DraftFor<K>; ai: boolean; fallback: Fallback | null }> {
  const [{ data: s }, { data: ss }, { data: types }, { data: facts }] = await Promise.all([
    supabase.from("studios").select("name, slug").eq("id", studioId).maybeSingle(),
    supabase.from("studio_settings").select("studio_voice").eq("studio_id", studioId).maybeSingle(),
    supabase.from("class_types").select("name").eq("studio_id", studioId).order("name").limit(12),
    // 149 (b): what may make people hurry, only when it is true.
    supabase.rpc("draft_facts", { p_studio_id: studioId }),
  ]);
  const studio = { name: s?.name ?? studioName, slug: s?.slug ?? "", voice: ss?.studio_voice ?? null, classes: (types ?? []).map((t) => t.name), facts: facts as DraftFacts | null };
  let fallback: Fallback = "ai_off";
  for (let go = 0; go < 2 && aiReady(); go++) {
    const r = await askAi(supabase, studioId, "action_draft", draftRequest(kind, action, studio, offer));
    if (!r.ok) { fallback = r.error === "ai_cap" ? "ai_cap" : "ai_off"; break; }
    const draft = readDraft(kind, parseApiResponse(r.message).text, studio, offer, action.do_it?.audience);
    if (draft) return { draft, ai: true, fallback: null };
    fallback = "ai_rule";
  }
  return { draft: writtenDraft(kind, action, studio, offer), ai: false, fallback };
}
