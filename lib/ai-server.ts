import type { SupabaseClient } from "@supabase/supabase-js";
import { meteredCall, type AiResult } from "@/lib/ai";

/** Decision 150: the only place the app reads the AI key, and only on the server. */
export const aiEnv = () => ({
  ANTHROPIC_API_KEY: process.env.ANTHROPIC_API_KEY,
  INTEGRATIONS_ENCRYPTION_KEY: process.env.INTEGRATIONS_ENCRYPTION_KEY,
});

export const aiReady = () => Boolean(process.env.ANTHROPIC_API_KEY);

/** One capped, logged call for the signed-in person. The model is the feature's own. */
export function askAi(
  supabase: SupabaseClient<any, any, any>, studioId: string,
  feature: "retention_draft" | "brand_kit" | "post_edit" | "action_draft" | "student_id",
  request: { system: string; messages: object[]; output_config?: object },
): Promise<AiResult> {
  if (typeof window !== "undefined") throw new Error("The AI helper runs on the server.");
  return meteredCall({ rpc: (fn, args) => supabase.rpc(fn, args), env: aiEnv(), studioId, feature, request });
}
