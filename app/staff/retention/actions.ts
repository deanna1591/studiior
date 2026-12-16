"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { renderBody } from "@/lib/email-body";
import { aiReady, askAi } from "@/lib/ai-server";
import { buildPrompt, buildBulkPrompt, followsStyle, parseDraft, parseApiResponse } from "@/lib/ai-draft";
import { signOff } from "@/lib/action-drafts";
import type { DraftFacts } from "@/lib/draft-style";

// Decision 79a — the retention panel's actions. Every write goes through a
// role-checked RPC (the page is manager-up or a routed front desk), so a stale
// page can only fail, never act around the gate.

/** The side-panel snapshot for one member. */
export async function fetchSnapshot(memberId: string) {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("member_snapshot", { p_member_id: memberId });
  if (error) return null;
  return data as Record<string, unknown>;
}

/** The effective retention_<situation> template (override or default), as the
 *  composer's markup text. `rendered` substitutes this member's placeholders;
 *  raw (bulk) keeps them so each member is rendered at send time. */
async function effectiveTemplate(studioId: string, situation: string) {
  const supabase = createClient();
  const key = `retention_${situation}`;
  const [{ data: def }, { data: ov }] = await Promise.all([
    supabase.from("notification_templates").select("subject, text_body").eq("key", key).maybeSingle(),
    supabase.from("notification_templates_overrides").select("subject, body")
      .eq("studio_id", studioId).eq("key", key).maybeSingle(),
  ]);
  return {
    subject: ov?.subject ?? def?.subject ?? "",
    body: ov?.body ?? def?.text_body ?? "",
  };
}

function fill(text: string, ctx: Record<string, string>) {
  return Object.entries(ctx).reduce(
    (acc, [k, v]) => acc.split(`{${k}}`).join(v ?? ""), text);
}

/** Pre-fill for ONE member: the template rendered with their own fields. */
export async function prefillEmail(studioId: string, memberId: string, situation: string) {
  const supabase = createClient();
  const [tpl, { data: ctx }] = await Promise.all([
    effectiveTemplate(studioId, situation),
    supabase.rpc("retention_email_context", { p_member_id: memberId, p_situation: situation }),
  ]);
  const c = (ctx ?? {}) as Record<string, string>;
  return { subject: fill(tpl.subject, c), body: fill(tpl.body, c) };
}

/** Pre-fill for a BULK send: the raw template, placeholders intact. */
export async function prefillBulk(studioId: string, situation: string) {
  return effectiveTemplate(studioId, situation);
}

export async function sendEmail(memberId: string, situation: string, subject: string, body: string) {
  const supabase = createClient();
  const { html, text } = renderBody(body, { accent: "{accent}" });
  const { data, error } = await supabase.rpc("send_retention_email", {
    p_member_id: memberId, p_situation: situation,
    p_subject: subject, p_body_html: html, p_body_text: text,
  });
  revalidatePath("/retention");
  if (error) return { ok: false, reason: error.message };
  return data as { ok: boolean; reason?: string };
}

export async function sendBulk(
  studioId: string, memberIds: string[], situation: string, subject: string, body: string) {
  const supabase = createClient();
  const { html, text } = renderBody(body, { accent: "{accent}" });
  const { data, error } = await supabase.rpc("send_retention_email_bulk", {
    p_member_ids: memberIds, p_situation: situation,
    p_subject: subject, p_body_html: html, p_body_text: text,
  });
  revalidatePath("/retention");
  if (error) return { sent: 0, skipped: [], error: error.message };
  return data as { sent: number; skipped: { member: string; reason: string }[] };
}

export async function sendTest(
  studioId: string, subject: string, body: string,
): Promise<{ ok: boolean; to?: string; error?: string }> {
  const supabase = createClient();
  const { html, text } = renderBody(body, { accent: "{accent}" });
  const { data, error } = await supabase.rpc("send_retention_test", {
    p_studio_id: studioId, p_subject: subject, p_body_html: html, p_body_text: text,
  });
  if (error) return { ok: false, error: error.message };
  return data as { ok: boolean; to?: string };
}

export async function logContact(memberId: string, situation: string, method: string) {
  const supabase = createClient();
  await supabase.rpc("record_contact", { p_member_id: memberId, p_situation: situation, p_method: method });
  revalidatePath("/retention");
  revalidatePath("/");
}

export async function snooze(taskId: string | null, memberId: string, situation: string, days: number) {
  const supabase = createClient();
  await supabase.rpc("snooze_task", {
    // p_task_id accepts null (no task yet → a follow_up is created); the generated
    // arg type is non-null, so pass null through.
    p_task_id: taskId as unknown as string,
    p_member_id: memberId, p_situation: situation, p_days: days,
  });
  revalidatePath("/retention");
}

export async function dismiss(taskId: string) {
  const supabase = createClient();
  await supabase.rpc("dismiss_task", { p_task_id: taskId });
  revalidatePath("/retention");
  revalidatePath("/");
}

/** Decision 149 (b): asked for once more when the answer is soft, claims something untrue or signs off twice. */
async function styledDraft(supabase: ReturnType<typeof createClient>, studioId: string, facts: DraftFacts | null, { system, user }: { system: string; user: string }) {
  const { data: s } = await supabase.from("studios").select("name, slug").eq("id", studioId).maybeSingle();
  const lines = signOff({ name: s?.name ?? "", slug: s?.slug ?? "" });
  let reason = "unreadable";
  for (let go = 0; go < 2; go++) {
    const r = await askAi(supabase, studioId, "retention_draft", { system, messages: [{ role: "user", content: user }] });
    if (!r.ok) return { reason: r.error === "ai_cap" ? "ai_cap" : "model_error" };
    const { text, inputTokens, outputTokens } = parseApiResponse(r.message);
    const draft = parseDraft(text.replace(/\s*—\s*/g, ", "));
    if (draft && followsStyle(draft, lines, facts, user)) return { draft, model: r.model, inputTokens, outputTokens };
    if (draft) reason = "style";
  }
  return { reason };
}
const draftFacts = async (supabase: ReturnType<typeof createClient>, studioId: string) =>
  (await supabase.rpc("draft_facts", { p_studio_id: studioId })).data as DraftFacts | null;

// Decision 79b — AI drafts. Opt-in (the toggle), capped per studio per month, and
// only when the platform key is set. Decision 150: the call goes through askAi,
// which holds the month's spending cap and writes the usage log. Refusals come back as reasons; nothing is sent.
export async function draftRetentionEmail(
  studioId: string, memberId: string, situation: string,
  currentSubject: string, currentBody: string,
): Promise<{ ok: boolean; subject?: string; body?: string; reason?: string }> {
  const supabase = createClient();
  const { data: gate, error } = await supabase.rpc("ai_draft_gate", { p_studio_id: studioId });
  if (error) return { ok: false, reason: "off" };
  const g = gate as { enabled: boolean; voice: string | null; model: string; cap: number; used: number };
  if (!g?.enabled) return { ok: false, reason: "off" };
  if (!aiReady()) return { ok: false, reason: "not_configured" };
  if ((g.used ?? 0) >= (g.cap ?? 200)) return { ok: false, reason: "cap" };

  const { data: ctx } = await supabase.rpc("retention_email_context", {
    p_member_id: memberId, p_situation: situation,
  });
  const facts = await draftFacts(supabase, studioId);
  const r = await styledDraft(supabase, studioId, facts, buildPrompt(
    (ctx ?? {}) as Record<string, string>, g.voice, currentSubject, currentBody, situation, facts));
  if (!r.draft) return { ok: false, reason: r.reason };
  const { draft, inputTokens, outputTokens } = r;

  await supabase.rpc("record_ai_draft", {
    p_studio_id: studioId, p_member_id: memberId, p_situation: situation,
    p_model: r.model ?? g.model, p_input_tokens: inputTokens as unknown as number, p_output_tokens: outputTokens as unknown as number,
  });
  return { ok: true, subject: draft.subject, body: draft.body };
}

/** The bulk variant: rewrite the shared template in the studio voice, KEEPING the
 *  {placeholders} (no one member). Usage is logged with member_id null. */
export async function draftRetentionBulk(
  studioId: string, situation: string, currentSubject: string, currentBody: string,
): Promise<{ ok: boolean; subject?: string; body?: string; reason?: string }> {
  const supabase = createClient();
  const { data: gate, error } = await supabase.rpc("ai_draft_gate", { p_studio_id: studioId });
  if (error) return { ok: false, reason: "off" };
  const g = gate as { enabled: boolean; voice: string | null; model: string; cap: number; used: number };
  if (!g?.enabled) return { ok: false, reason: "off" };
  if (!aiReady()) return { ok: false, reason: "not_configured" };
  if ((g.used ?? 0) >= (g.cap ?? 200)) return { ok: false, reason: "cap" };

  const facts = await draftFacts(supabase, studioId);
  const r = await styledDraft(supabase, studioId, facts, buildBulkPrompt(g.voice, currentSubject, currentBody, situation, facts));
  if (!r.draft) return { ok: false, reason: r.reason };
  const { draft, inputTokens, outputTokens } = r;
  await supabase.rpc("record_ai_draft", {
    p_studio_id: studioId, p_member_id: null as unknown as string, p_situation: situation,
    p_model: r.model ?? g.model, p_input_tokens: inputTokens as unknown as number, p_output_tokens: outputTokens as unknown as number,
  });
  return { ok: true, subject: draft.subject, body: draft.body };
}
