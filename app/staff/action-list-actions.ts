"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext, isManagerUp } from "@/lib/auth";
import { aiReady, askAi } from "@/lib/ai-server";
import { parseApiResponse } from "@/lib/ai-draft";
import {
  audienceFilter, codeDraft, draftRequest, pageFor, readDraft, writtenDraft,
  type DraftAction, type DraftFor, type DraftKind, type DraftOffer, type Fallback,
} from "@/lib/action-drafts";
import type { Json } from "@/lib/database.types";

/**
 * Decision 149: the buttons on "This week's actions". Owner and manager; every
 * function refuses everyone else in the database. "Do it now" writes a draft or
 * opens a page. Nothing here sends, publishes, prices or moves anything.
 */
export type ListResult = { ok: true; message?: string } | { ok: false; message: string };
type Saved = DraftAction & { id: string; studio_id: string; status: string; draft: Json | null; campaign_id: string | null };

const said = (m: string) => m.replace(/^PT\d+:?\s*/, "") || "That did not work. Try again.";
const refresh = () => { revalidatePath("/"); revalidatePath("/retention"); };

/** The draft in the studio's voice, with its best offer (149 (a)). The app's own text only when AI is off, capped or broke a rule twice. */
async function write<K extends DraftKind>(kind: K, action: Saved, studioName: string): Promise<{ draft: DraftFor<K>; ai: boolean; fallback: Fallback | null }> {
  const supabase = createClient();
  const [{ data: s }, { data: ss }, { data: types }, { data: best }] = await Promise.all([
    supabase.from("studios").select("name, slug").eq("id", action.studio_id).maybeSingle(),
    supabase.from("studio_settings").select("studio_voice").eq("studio_id", action.studio_id).maybeSingle(),
    supabase.from("class_types").select("name").eq("studio_id", action.studio_id).order("name").limit(12),
    supabase.rpc("owner_action_offer", { p_id: action.id }),
  ]);
  const offer = best as unknown as DraftOffer | null;
  const studio = { name: s?.name ?? studioName, slug: s?.slug ?? "", voice: ss?.studio_voice ?? null, classes: (types ?? []).map((t) => t.name) };
  let fallback: Fallback = "ai_off";
  for (let go = 0; go < 2 && aiReady(); go++) {
    const r = await askAi(supabase, action.studio_id, "action_draft", draftRequest(kind, action, studio, offer));
    if (!r.ok) { fallback = r.error === "ai_cap" ? "ai_cap" : "ai_off"; break; }
    const draft = readDraft(kind, parseApiResponse(r.message).text, studio, offer, action.do_it?.audience);
    if (draft) return { draft, ai: true, fallback: null };
    fallback = "ai_rule";
  }
  return { draft: writtenDraft(kind, action, studio, offer), ai: false, fallback };
}

export async function doItNow(id: string): Promise<ListResult> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { ok: false, message: "This list is for owners and managers." };
  const supabase = createClient();
  const { data } = await supabase.rpc("owner_action_get", { p_id: id });
  const a = data as unknown as Saved | null;
  if (!a || a.studio_id !== ctx.studioId || a.status !== "open") return { ok: false, message: "That action is not here any more. Refresh the page." };
  const kind = a.do_it?.kind ?? "page";
  const keep = (draft: object, campaign?: string) =>
    supabase.rpc("owner_action_drafted", { p_id: id, p_draft: draft as Json, p_campaign_id: campaign });
  let to: string;

  if (kind === "email") {
    if (a.campaign_id) {
      const { data: c } = await supabase.from("campaigns").select("id").eq("id", a.campaign_id).maybeSingle();
      if (c) redirect(`/campaigns/${c.id}`);
    }
    const { draft, ai, fallback } = await write("email", a, ctx.studioName);
    const { data: c, error } = await supabase.from("campaigns")
      .insert({ studio_id: ctx.studioId, created_by: ctx.userId, subject: draft.subject, body: draft.body,
                audience: audienceFilter(a.do_it?.audience) as Json, drafted_by_ai: ai, draft_fallback: fallback })
      .select("id").single();
    if (error || !c) return { ok: false, message: "The draft could not be saved. Try again." };
    await keep({ ...draft, ai, fallback }, c.id);
    to = `/campaigns/${c.id}`;
  } else if (kind === "push") {
    let d = a.draft as unknown as (DraftFor<"push"> & { ai?: boolean; fallback?: Fallback | null }) | null;
    if (!d) { const w = await write("push", a, ctx.studioName); d = { ...w.draft, ai: w.ai, fallback: w.fallback }; await keep(d); }
    to = `/campaigns/push?${new URLSearchParams({ title: d.title, body: d.body, link: d.link, by: d.ai ? "ai" : d.fallback ?? "ai_off" })}`;
  } else if (kind === "post") {
    if (!a.draft) { const { draft, ai, fallback } = await write("post", a, ctx.studioName); await keep({ ...draft, ai, fallback }); }
    to = `/settings/marketing/schedule-posts?action=${id}`;
  } else if (kind === "code") {
    if (!a.draft) {
      const { data: plans } = await supabase.from("membership_plans").select("id, type, visibility, private_pack").eq("studio_id", ctx.studioId).eq("status", "active").order("sort_order");
      const today = new Intl.DateTimeFormat("en-CA", { timeZone: ctx.timeZone }).format(new Date());
      await keep(codeDraft(today, plans ?? []));
    }
    to = `/settings/promotions/codes?action=${id}`;
  } else {
    to = pageFor(a.do_it?.page)[0];
  }
  refresh();
  redirect(to);
}

async function set(id: string, to: string, reason?: string): Promise<ListResult> {
  const { error } = await createClient().rpc("owner_action_set", { p_id: id, p_to: to, p_reason: reason });
  if (error) return { ok: false, message: said(error.message) };
  refresh();
  return { ok: true };
}
export const markDone = async (id: string) => set(id, "done");
export const skipAction = async (id: string, reason: string | null) => set(id, "skip", reason ?? undefined);
export const allowAgain = async (id: string) => set(id, "clear");

const NO_REVIEW: Record<string, string> = {
  already_run: "The review has already run today. It can run again tomorrow.",
  running: "The review is being written now.",
};
export async function refreshReview(): Promise<ListResult> {
  const ctx = await getStaffContext();
  if (!ctx || !isManagerUp(ctx.role)) return { ok: false, message: "The review is for owners and managers." };
  const { data, error } = await createClient().rpc("owner_review_refresh", { p_studio_id: ctx.studioId });
  if (error) return { ok: false, message: said(error.message) };
  const r = data as unknown as { ok: boolean; reason?: string; error?: string | null };
  refresh();
  if (!r.ok) return { ok: false, message: NO_REVIEW[r.reason ?? ""] ?? "The review did not start." };
  return { ok: true, message: r.error === "list_full" ? "The list is full, so the review updated the figures. Finish or skip an action to make room." : undefined };
}
