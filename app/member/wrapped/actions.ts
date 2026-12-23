"use server";

import { createClient } from "@/lib/supabase/server";
import { getMemberContext } from "@/lib/auth";

/**
 * Decision 152, build 3 — the member's first open of their Wrapped.
 *
 * Called by the player once the page is on the member's screen. my_wrapped_open
 * decides everything: only a real, eligible member on a published season, and
 * the offer is written once (every later call returns the same end). It
 * returns the stored end and the server's clock, which is what the countdown
 * is drawn from.
 */
export async function openWrapped(): Promise<{ expiresAt: string | null; now: string | null } | null> {
  const ctx = await getMemberContext();
  if (!ctx) return null;
  const { data, error } = await createClient().rpc("my_wrapped_open", { p_studio_id: ctx.studioId });
  if (error || !data) return null;
  const d = data as { now?: string; offer?: { expires_at?: string; live?: boolean } | null };
  return { expiresAt: d.offer?.live ? d.offer.expires_at ?? null : null, now: d.now ?? null };
}
