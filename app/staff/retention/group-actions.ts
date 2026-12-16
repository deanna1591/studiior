"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext, isManagerUp } from "@/lib/auth";
import { writeDraft } from "@/lib/draft-writer";
import { GROUPS, groupAction, type GroupKey, type Person } from "@/lib/retention-groups";
import type { DraftOffer, Fallback } from "@/lib/action-drafts";
import { renderBody, fillLinkTokens } from "@/lib/email-body";
import { staffMemberOrigin } from "@/lib/member-urls-server";

/**
 * Decision 106 (b): the email to the members ticked in a Retention group. The
 * database holds the rules: who may send, who said yes to news, and that one
 * approval sends once. Opening and testing save nothing.
 */
type Fail = { ok: false; message: string };
const said = (m: string) => (/permission|JWT/i.test(m) ? "That did not work. Try again." : m.replace(/^PT\d+:?\s*/, "")) || "That did not work. Try again.";
const only: Fail = { ok: false, message: "Emails to a group are for owners and managers." };

async function manager() {
  const ctx = await getStaffContext();
  return ctx && isManagerUp(ctx.role) ? ctx : null;
}

export async function openGroupEmail(group: GroupKey, memberIds: string[]):
  Promise<{ ok: true; people: Person[]; subject: string; body: string; ai: boolean; fallback: Fallback | null } | Fail> {
  const ctx = await manager();
  if (!ctx || !GROUPS[group]) return only;
  const supabase = createClient();
  const { data, error } = await supabase.rpc("retention_group_open", { p_studio_id: ctx.studioId, p_member_ids: memberIds, p_audience: GROUPS[group].offer });
  if (error) return { ok: false, message: said(error.message) };
  const { offer, people } = data as unknown as { offer: DraftOffer | null; people: Person[] };
  // Nobody to write to, so no AI call is spent on it.
  if (!people.some((p) => !p.reason)) return { ok: true, people, subject: "", body: "", ai: false, fallback: null };
  const { draft, ai, fallback } = await writeDraft(supabase, ctx.studioId, ctx.studioName, "email", groupAction(group), offer);
  return { ok: true, people, ...draft, ai, fallback };
}

/** The booking and plans links are this studio's, as a one-off campaign fills them. */
async function rendered(supabase: ReturnType<typeof createClient>, studioId: string, body: string) {
  const { data: s } = await supabase.from("studios").select("slug").eq("id", studioId).maybeSingle();
  const origin = s?.slug ? await staffMemberOrigin(supabase, s.slug) : null;
  return renderBody(origin ? fillLinkTokens(body, { book_url: `${origin}/book`, plans_url: `${origin}/account/plan` }) : body, { accent: "{accent}" });
}

export async function testGroupEmail(subject: string, body: string): Promise<{ ok: true; sentence: string } | Fail> {
  const ctx = await manager();
  if (!ctx) return only;
  const supabase = createClient();
  const r = await rendered(supabase, ctx.studioId, body);
  const { data, error } = await supabase.rpc("retention_group_test", { p_studio_id: ctx.studioId, p_subject: subject, p_body_html: r.html, p_body_text: r.text });
  if (error) return { ok: false, message: said(error.message) };
  return { ok: true, sentence: (data as { sentence: string }).sentence };
}

export async function sendGroupEmail(
  id: string, group: GroupKey, memberIds: string[], subject: string, body: string, ai: boolean, fallback: Fallback | null,
): Promise<{ ok: true; sentence: string } | Fail> {
  const ctx = await manager();
  if (!ctx) return only;
  const supabase = createClient();
  const r = await rendered(supabase, ctx.studioId, body);
  const { data, error } = await supabase.rpc("retention_group_send", {
    p_id: id, p_studio_id: ctx.studioId, p_group: group, p_member_ids: memberIds,
    p_subject: subject, p_body: body, p_body_html: r.html, p_body_text: r.text, p_ai: ai, p_fallback: fallback ?? undefined,
  });
  if (error) return { ok: false, message: said(error.message) };
  revalidatePath("/retention"); revalidatePath("/campaigns");
  return { ok: true, sentence: (data as { sentence: string }).sentence };
}
