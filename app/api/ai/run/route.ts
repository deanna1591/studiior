import { aiRunResponse } from "@/lib/ai";
import { aiEnv } from "@/lib/ai-server";

export const dynamic = "force-dynamic";
export const fetchCache = "force-no-store";
export const revalidate = 0;
export const runtime = "nodejs";
export const maxDuration = 60;

/**
 * Decision 150: the timed AI calls (dashboard sentences, weekly summary). Called
 * by the database (ai_post_run, pg_net), signed with the studio's Decision 128
 * dispatch key. Refuses anything unsigned, wrongly signed, stale or of another
 * purpose with 401 and calls nothing.
 */
export async function POST(req: Request) {
  return aiRunResponse(req, { env: aiEnv(), now: Date.now(), log: (line) => console.warn(line) });
}
