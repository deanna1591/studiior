"use server";

import { typedNumbers } from "@/lib/creator-points";
import type { Preview } from "@/lib/creator-remind";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";
import { autoMap, buildImport, parseCsvText, validateAddCreator, type ImportReport } from "@/lib/creator";
import { creatorSwitchOutcome } from "@/lib/creator-switch-off";
import { renderBody } from "@/lib/email-body";
import { fillOpenSessions, remindToast, sentToast, type AudienceCount, type RemindResult } from "@/lib/creator-open";
import type { Json } from "@/lib/database.types";
import type { StaffAddFields } from "@/lib/creator-staff-add";

/**
 * Decision 134 (Creator Collab, Build A): the staff actions. Every one calls a
 * definer function that checks manager-up itself; nothing here is the boundary.
 */

export type CreatorState = { ok: boolean; message: string } | null;

function sentence(error: { code?: string; message: string } | null, fallback = "That could not be done."): string {
  if (!error) return fallback;
  if (error.code === "PT403") return "Creator Collab is the owner's or a manager's to run.";
  if (["PT400", "PT404", "PT409"].includes(error.code ?? "")) return error.message;
  return fallback;
}

export async function createCampaign(_prev: CreatorState, fd: FormData): Promise<CreatorState & { id?: string }> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_campaign_save", {
    p_studio_id: ctx.studioId, p_id: null as unknown as string,
    p_fields: { name: String(fd.get("name") ?? "") },
  });
  if (error) return { ok: false, message: sentence(error) };
  revalidatePath("/creators");
  return { ok: true, message: "Campaign created.", id: (data as { id?: string })?.id };
}

const NUM = ["free_classes", "monthly_cap", "creator_min_bookings", "selection_day", "posting_days", "insights_days",
             "winners_per_round", "prize_classes", "prize_validity_days"] as const;

export async function saveSettings(_prev: CreatorState, fd: FormData): Promise<CreatorState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const id = String(fd.get("campaign_id") ?? "");
  const fields: Record<string, unknown> = { name: String(fd.get("name") ?? "") };
  for (const k of NUM) {
    const v = String(fd.get(k) ?? "").trim();
    fields[k] = v === "" ? null : Number(v);
  }
  fields.deliverables = fd.getAll("deliverables").map(String);
  fields.rights_text = String(fd.get("rights_text") ?? "");
  fields.not_selected_promo_id = String(fd.get("not_selected_promo_id") ?? "");
  // Decision 134 (p): the judges and the rubric are no longer used; what is saved stays.
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_campaign_save", {
    p_studio_id: ctx.studioId, p_id: id, p_fields: fields as never,
  });
  if (error) return { ok: false, message: sentence(error) };
  revalidatePath(`/creators/${id}`);
  return { ok: true, message: "Saved." };
}

export async function setCampaignStatus(_prev: CreatorState, fd: FormData): Promise<CreatorState> {
  const id = String(fd.get("campaign_id") ?? "");
  const status = String(fd.get("status") ?? "");
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_campaign_set_status", { p_campaign_id: id, p_status: status });
  if (error) return { ok: false, message: sentence(error) };
  revalidatePath(`/creators/${id}`);
  revalidatePath("/creators");
  const ended = Number((data as { tryouts_ended?: number })?.tryouts_ended ?? 0);
  return { ok: true, message: status === "closed"
    ? `Closed. ${ended} unused free ${ended === 1 ? "class ends" : "classes end"} today.`
    : status === "paused" ? "Paused. No new invites or bookings until you reopen it." : "Open." };
}

export async function setRoundCap(_prev: CreatorState, fd: FormData): Promise<CreatorState> {
  const id = String(fd.get("campaign_id") ?? "");
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_round_set_cap", {
    p_campaign_id: id, p_month: String(fd.get("month") ?? ""), p_cap: Number(fd.get("cap") ?? 0),
  });
  if (error) return { ok: false, message: sentence(error) };
  revalidatePath(`/creators/${id}`);
  return { ok: true, message: "Cap saved." };
}

export type ImportState =
  | { ok: true; message: string; report: Omit<ImportReport, "rows"> & { added: number; skipped: number } }
  | { ok: false; message: string }
  | null;

/** Parse and map the CSV here (lib/creator.mjs), then hand the rows to creator_import. */
export async function importCsv(_prev: ImportState, fd: FormData): Promise<ImportState> {
  const id = String(fd.get("campaign_id") ?? "");
  const file = fd.get("file");
  if (!(file instanceof File) || file.size === 0) return { ok: false, message: "Choose a CSV file." };
  if (file.size > 5_000_000) return { ok: false, message: "That file is over 5 MB." };
  const table = parseCsvText(await file.text());
  if (table.length < 2) return { ok: false, message: "That file has no rows under the header." };
  const mapping = autoMap(table[0]);
  // A column chosen on the form wins over the automatic match.
  for (const [k, v] of fd.entries()) {
    if (!k.startsWith("map_") || String(v) === "") continue;
    if (String(v) === "-") delete mapping[k.slice(4)];
    else mapping[k.slice(4)] = Number(v);
  }
  if (mapping.email == null && mapping.instagram == null) {
    return { ok: false, message: "We could not find an Email or Instagram column. Check the header row." };
  }
  const built = buildImport(table, mapping);
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_import", { p_campaign_id: id, p_rows: built.rows as never });
  if (error) return { ok: false, message: sentence(error) };
  const r = data as { added: number; skipped: number; needs_review: number };
  revalidatePath(`/creators/${id}`);
  return {
    ok: true,
    message: `${r.added} added, ${r.skipped} already here, ${built.duplicates.length} duplicate${built.duplicates.length === 1 ? "" : "s"} in the file, ${built.review.length} to review.`,
    report: { duplicates: built.duplicates, review: built.review, total: built.total, added: r.added, skipped: r.skipped },
  };
}

export type BulkState = { ok: boolean; message: string; skipped?: { name: string; reason: string }[] } | null;

export async function bulkAction(_prev: BulkState, fd: FormData): Promise<BulkState> {
  const id = String(fd.get("campaign_id") ?? "");
  const action = String(fd.get("action") ?? "");
  const ids = fd.getAll("applicant_id").map(String).filter(Boolean);
  if (ids.length === 0) return { ok: false, message: "Tick at least one applicant." };
  const supabase = createClient();
  if (action === "invite" || action === "resend") {
    const { data, error } = await supabase.rpc("creator_invite", { p_applicant_ids: ids, p_resend: action === "resend" });
    if (error) return { ok: false, message: sentence(error) };
    const r = data as { sent: number; skipped: { name: string; reason: string }[] };
    revalidatePath(`/creators/${id}`);
    return { ok: true, message: `${r.sent} ${action === "resend" ? "re-sent" : "invited"}${r.skipped.length ? `, ${r.skipped.length} skipped` : ""}.`, skipped: r.skipped };
  }
  if (action === "not_selected" || action === "withdrawn") {
    const { data, error } = await supabase.rpc("creator_set_decision", {
      p_applicant_ids: ids, p_decision: action, p_round: null as unknown as string,
    });
    if (error) return { ok: false, message: sentence(error) };
    revalidatePath(`/creators/${id}`);
    const n = Number((data as { updated?: number })?.updated ?? 0);
    return { ok: true, message: `${n} marked ${action === "withdrawn" ? "withdrawn" : "not selected"}.` };
  }
  return { ok: false, message: "Unknown action." };
}

export async function updateApplicant(_prev: CreatorState, fd: FormData): Promise<CreatorState> {
  const id = String(fd.get("campaign_id") ?? "");
  const applicant = String(fd.get("applicant_id") ?? "");
  const fields: Record<string, unknown> = {};
  for (const k of ["name", "email", "instagram_handle", "follower_count"]) {
    if (fd.has(k)) fields[k] = String(fd.get(k) ?? "");
  }
  if (fd.has("needs_review")) fields.needs_review = fd.get("needs_review") === "1";
  if (fd.has("eligibility")) {
    const e = String(fd.get("eligibility"));
    fields.eligibility_override = e === "auto" ? null : e === "on";
    fields.eligibility_reason = String(fd.get("eligibility_reason") ?? "");
  }
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_applicant_update", { p_applicant_id: applicant, p_fields: fields as never });
  if (error) return { ok: false, message: sentence(error) };
  revalidatePath(`/creators/${id}`);
  return { ok: true, message: "Saved." };
}

/** Decision 134 (b): "Needs a fix" on a submitted post or insights, with a note the creator is emailed. */
export async function requestFix(_prev: CreatorState, fd: FormData): Promise<CreatorState> {
  const id = String(fd.get("campaign_id") ?? "");
  const note = String(fd.get("note") ?? "").trim();
  if (!note) return { ok: false, message: "Say what needs fixing." };
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_request_fix", {
    p_applicant_id: String(fd.get("applicant_id") ?? ""), p_kind: String(fd.get("kind") ?? ""), p_note: note,
  });
  if (error) {
    return { ok: false, message: error.code === "PT403" ? "Asking for a fix is for staff of the studio." : sentence(error) };
  }
  revalidatePath(`/creators/${id}`);
  return { ok: true, message: "Sent. The creator has the note by email." };
}

// --- The schedule popup's Creator session card ---------------------------------

export type CreatorSessionInfo = {
  creator_campaign_id: string | null;
  campaigns: { id: string; name: string; status: string; minimum: number }[];
  bookings: number;
  is_private: boolean;
  /** Decision 134 (a): the class's own minimum and whether the studio runs flex. */
  minimum: number | null;
  flex_enabled: boolean;
} | null;

export async function creatorSessionInfo(occurrenceId: string): Promise<CreatorSessionInfo> {
  const supabase = createClient();
  const { data } = await supabase.rpc("creator_session_state", { p_occurrence_id: occurrenceId });
  return (data as CreatorSessionInfo) ?? null;
}

/** Decision 134 (k): `confirm` is the answer to the "cancels it now" warning. */
export type CreatorSwitchState = { ok: boolean; message: string; confirm?: boolean; cancelled?: boolean } | null;

export async function setCreatorSession(occurrenceId: string, campaignId: string | null,
                                        confirm = false): Promise<CreatorSwitchState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("set_creator_session", {
    p_occurrence_id: occurrenceId, p_campaign_id: campaignId as string, p_confirm: confirm,
  });
  if (error) return { ok: false, message: sentence(error) };
  const out = creatorSwitchOutcome(data as { ok?: boolean; reason?: string; decided?: string } | null, !!campaignId);
  if (out.ok) {
    revalidatePath("/schedule");
    revalidatePath(`/roster/${occurrenceId}`);
  }
  return out;
}

// --- Decision 134 (c): the round page -------------------------------------------

const monthWord = (ymd: string) =>
  new Intl.DateTimeFormat("en-GB", { timeZone: "UTC", month: "long" }).format(new Date(`${ymd.slice(0, 10)}T00:00:00Z`));

const roundPath = (campaignId: string, round: string) => `/creators/${campaignId}/round/${round.slice(0, 7)}`;

/** Decision 134 (p): read the posts' public numbers now, once a day. The answer arrives in a few minutes. */
export async function readNumbersNow(campaignId: string, round: string): Promise<CreatorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_read_now", { p_campaign_id: campaignId });
  if (error) return { ok: false, message: sentence(error) };
  revalidatePath(roundPath(campaignId, round));
  const r = data as { status: string; note: string | null };
  return r.status === "failed"
    ? { ok: false, message: `The read did not work (${r.note ?? "no answer"}).` }
    : { ok: true, message: "Reading the numbers now. They arrive in a few minutes." };
}

/** Decision 134 (p) part 7: a Reel's numbers typed in by hand. */
export async function enterNumbers(campaignId: string, round: string, applicantId: string,
                                   raw: Record<string, string>): Promise<CreatorState> {
  const v = typedNumbers(raw);
  if (!v.ok) return { ok: false, message: v.message };
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_numbers_enter", { p_applicant_id: applicantId, p_numbers: v.numbers });
  if (error) return { ok: false, message: sentence(error) };
  revalidatePath(roundPath(campaignId, round));
  return { ok: true, message: "Saved, marked Entered by the studio." };
}

/**
 * Confirm winners: the prize for each, everyone else to the next open round, the
 * round closed. A choice other than the suggested one needs a reason (134 (p)).
 */
export async function confirmWinners(campaignId: string, round: string, applicantIds: string[], reason = ""): Promise<CreatorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_confirm_winners", {
    p_campaign_id: campaignId, p_round: round, p_applicant_ids: applicantIds,
    ...(reason.trim() ? { p_reason: reason.trim() } : {}),
  });
  if (error) return { ok: false, message: sentence(error) };
  const r = data as { winners: number; moved: number; emailed: number; next_round: string };
  revalidatePath(`/creators/${campaignId}`);
  revalidatePath(`/creators/${campaignId}/round/${round.slice(0, 7)}`);
  return {
    ok: true,
    message: `${r.winners} ${r.winners === 1 ? "winner" : "winners"} confirmed. ${r.moved} moved to ${monthWord(r.next_round)}`
      + (r.emailed > 0 ? `, ${r.emailed} emailed that they're still in the running.` : "."),
  };
}

/** Withdraw a winner's prize, with a note the creator is emailed. */
export async function withdrawPrize(campaignId: string, round: string, applicantId: string, note: string): Promise<CreatorState> {
  if (!note.trim()) return { ok: false, message: "Add a note for the creator." };
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_withdraw_prize", { p_applicant_id: applicantId, p_note: note });
  if (error) return { ok: false, message: sentence(error) };
  revalidatePath(`/creators/${campaignId}`);
  revalidatePath(`/creators/${campaignId}/round/${round.slice(0, 7)}`);
  return { ok: true, message: "Prize withdrawn. The creator has the note by email." };
}

/**
 * Decision 134 (e): one creator by hand. The sheet's fields are checked with
 * the importer's rules (validateAddCreator); creator_applicant_add checks them
 * again, refuses a handle or email already in the campaign, and adds the row as
 * source manual. Returns the new id so the list can highlight it.
 */
export type AddCreatorState = {
  ok: boolean; message: string; id?: string; errors?: Record<string, string>;
} | null;

export async function addCreator(_prev: AddCreatorState, fd: FormData): Promise<AddCreatorState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const id = String(fd.get("campaign_id") ?? "");
  const raw: Record<string, string> = {};
  for (const k of ["name", "instagram_handle", "email", "sample_link", "collab_style", "notes", "follower_count"]) {
    raw[k] = String(fd.get(k) ?? "");
  }
  const v = validateAddCreator(raw);
  if (!v.ok) return { ok: false, message: Object.values(v.errors)[0] ?? "Check the fields.", errors: v.errors };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_applicant_add", {
    p_campaign_id: id, p_fields: v.values as never,
  });
  if (error) return { ok: false, message: sentence(error) };
  revalidatePath(`/creators/${id}`);
  const newId = (data as { id?: string } | null)?.id;
  return { ok: true, message: `${v.values.name} is added. Tick them in the list to invite.`, id: newId };
}


// --- Decision 134 (l): Remind and Remind all -----------------------------------

/** One creator (ids given) or everyone who owes something (ids null). */
export async function remindCreators(campaignId: string, applicantIds: string[] | null): Promise<CreatorState> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_remind", {
    p_campaign_id: campaignId, p_applicant_ids: applicantIds ?? undefined,
  });
  if (error) return { ok: false, message: sentence(error) };
  const r = data as unknown as RemindResult;
  revalidatePath(`/creators/${campaignId}`);
  return { ok: (r.sent ?? 0) > 0, message: remindToast(r) };
}

/** Step 69b: the preview Remind opens; nothing is sent by it. */
export async function previewReminders(campaignId: string, applicantIds: string[] | null): Promise<{ ok: true; preview: Preview } | { ok: false; message: string }> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_remind_preview", {
    p_campaign_id: campaignId, p_applicant_ids: applicantIds ?? undefined,
  });
  if (error) return { ok: false, message: sentence(error) };
  return { ok: true, preview: data as unknown as Preview };
}

// --- Decision 134 (m): Email creators ------------------------------------------

/** Step 69a: one month on offer. */
export type MonthContext = { month: string; month_start: string; seats_left: number; sessions: string[] };
export type MessageContext = {
  campaign_name: string | null; month: string | null; month_start: string | null; seats_left: number; sessions: string[];
  months: MonthContext[];
  creator_link: string; post_link: string; insights_link: string; fix_link: string; sends_today: number;
};
export type MessageDraft = { id: string | null; subject: string; body: string; audience: string;
                             applicantIds: string[]; pushLine: string; month: string | null };
export type MessageResult = { ok: true; id?: string; sentence?: string } | { error: string };

/** The live count for an audience, with what the confirm sheet needs. */
export async function creatorAudience(campaignId: string, audience: string, ids: string[]):
  Promise<AudienceCount | { error: string }> {
  const supabase = createClient();
  const { data, error } = await supabase.rpc("creator_message_audience", {
    p_campaign_id: campaignId, p_audience: audience, p_ids: ids,
  });
  if (error) return { error: sentence(error) };
  return data as unknown as AudienceCount;
}

// Every save stores the rendered body on the row (the campaign composer's rule,
// Decision 77): the open sessions are put in here, at save and again at send,
// and the database fills each creator's own values.
async function persistMessage(campaignId: string, d: MessageDraft):
  Promise<{ supabase: ReturnType<typeof createClient>; id: string } | { error: string }> {
  const supabase = createClient();
  const { data: ctx, error: e1 } = await supabase.rpc("creator_message_context", { p_campaign_id: campaignId });
  if (e1) return { error: sentence(e1) };
  // Step 69a: the chosen month's sessions, or the default month's.
  const c = ctx as unknown as MessageContext;
  const chosen = d.month ? (c?.months ?? []).find((m) => m.month_start === d.month) : null;
  const sessions = ((chosen ? chosen.sessions : c?.sessions) ?? []) as string[];
  const r = renderBody(fillOpenSessions(d.body, sessions), { accent: "{accent}" });
  const { data, error } = await supabase.rpc("creator_message_save", {
    // A new draft has no id yet: null makes one.
    p_campaign_id: campaignId, p_id: (d.id ?? null) as unknown as string,
    p_fields: { subject: d.subject, body: d.body, body_html: r.html, body_text: r.text, audience: d.audience,
                applicant_ids: d.applicantIds, push_line: d.pushLine, month: d.month ?? "" } as unknown as Json,
  });
  if (error) return { error: sentence(error) };
  return { supabase, id: (data as { id: string }).id };
}

export async function saveCreatorMessage(campaignId: string, d: MessageDraft): Promise<MessageResult> {
  const p = await persistMessage(campaignId, d);
  if ("error" in p) return { error: p.error };
  revalidatePath(`/creators/${campaignId}`);
  return { ok: true, id: p.id, sentence: "Draft saved." };
}

export async function testCreatorMessage(campaignId: string, d: MessageDraft): Promise<MessageResult> {
  const p = await persistMessage(campaignId, d);
  if ("error" in p) return { error: p.error };
  const { data, error } = await p.supabase.rpc("creator_message_test", { p_message_id: p.id });
  if (error) return { error: sentence(error) };
  revalidatePath(`/creators/${campaignId}`);
  return { ok: true, id: p.id, sentence: (data as { sentence?: string })?.sentence ?? "Test sent." };
}

export async function sendCreatorMessage(campaignId: string, d: MessageDraft): Promise<MessageResult> {
  const p = await persistMessage(campaignId, d);
  if ("error" in p) return { error: p.error };
  const { data, error } = await p.supabase.rpc("creator_message_send", { p_message_id: p.id });
  if (error) return { error: sentence(error) };
  revalidatePath(`/creators/${campaignId}`);
  return { ok: true, sentence: sentToast(data as { sent?: number; skipped?: number }) };
}

/**
 * Decision 134 (o): owner, manager or front desk add (or edit) a creator's post
 * or insights. Screenshots are already in the bucket. The function checks the role.
 */
export async function staffAddDeliverables(applicantId: string, fields: StaffAddFields): Promise<CreatorState> {
  const supabase = createClient();
  const { error } = await supabase.rpc("creator_staff_submit", {
    p_applicant_id: applicantId, p_fields: fields as unknown as Json,
  });
  if (error) {
    return { ok: false, message: error.code === "PT403" ? "Adding a creator's post is for the front desk, a manager or the owner." : sentence(error) };
  }
  revalidatePath("/creators", "layout");
  return { ok: true, message: "Saved." };
}
