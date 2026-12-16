"use server";

import { createClient } from "@/lib/supabase/server";
import { getStaffContext, isManagerUp } from "@/lib/auth";
import { writeDraft } from "@/lib/draft-writer";
import { groupAction } from "@/lib/retention-groups";
import type { DraftOffer, Fallback } from "@/lib/action-drafts";
import { fillLinkTokens } from "@/lib/email-body";
import { staffMemberOrigin } from "@/lib/member-urls-server";

/**
 * Decision 149 (b): one WhatsApp message for the members whose plan ends soon,
 * to check, change and copy. Nothing is sent, saved or logged as a contact.
 */
export async function writeWhatsapp(): Promise<{ ok: true; text: string; ai: boolean; fallback: Fallback | null } | { ok: false; message: string }> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { ok: false, message: "This list is for owners and managers." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("retention_group_open", { p_studio_id: ctx.studioId, p_member_ids: [], p_audience: "expiring" });
  if (error) return { ok: false, message: "That did not work. Try again." };
  const offer = (data as unknown as { offer: DraftOffer | null }).offer;
  const { draft, ai, fallback } = await writeDraft(supabase, ctx.studioId, ctx.studioName, "whatsapp", groupAction("ending"), offer);
  const { data: s } = await supabase.from("studios").select("slug").eq("id", ctx.studioId).maybeSingle();
  const origin = s?.slug ? await staffMemberOrigin(supabase, s.slug) : null;
  const text = origin ? fillLinkTokens(draft.text, { book_url: `${origin}/book`, plans_url: `${origin}/account/plan` }) : draft.text;
  return { ok: true, text, ai, fallback };
}
