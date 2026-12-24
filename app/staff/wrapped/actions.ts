"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";

/**
 * Decision 152, build 4 — everything the staff Wrapped page writes.
 *
 * Each action calls one database function that re-checks "owner or manager of
 * this season's studio" itself (PT403), so a stale page or a hand-made request
 * can only be refused. Nothing here decides who is told: the database does.
 */
export type WrappedState = { ok: boolean; message: string } | null;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const FONT_BUCKET = "studio-fonts";
const FONT_EXT = ["woff2", "otf", "ttf"];

function refusal(error: { code?: string; message: string }): string {
  if ((error.code ?? "") === "PT403") return "Only owners and managers can do this.";
  return error.message;
}

/** Publish, Pause or Resume. `confirmEarly` is the owner's second confirmation. */
export async function setWrappedStatus(
  seasonId: string, action: "publish" | "pause" | "resume", confirmEarly: boolean,
): Promise<WrappedState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  if (!UUID.test(seasonId)) return { ok: false, message: "No season." };
  const { data, error } = await createClient().rpc("wrapped_set_status", {
    p_season_id: seasonId, p_action: action, p_confirm_early: confirmEarly,
  });
  if (error) return { ok: false, message: refusal(error) };
  const d = (data ?? {}) as { status?: string; emails?: number; pushes?: number; held?: number };
  revalidatePath("/wrapped");
  const n = (v: number | undefined, one: string, many: string) => `${v ?? 0} ${(v ?? 0) === 1 ? one : many}`;
  if (action === "publish") {
    return { ok: true, message: `Published. ${n(d.emails, "email", "emails")} and ${n(d.pushes, "push", "pushes")} are on their way.` };
  }
  if (action === "pause") {
    return { ok: true, message: `Paused. No member can see Wrapped now. ${n(d.held, "waiting message is", "waiting messages are")} held.` };
  }
  return { ok: true, message: `Resumed. Nobody is told twice. ${n((d.emails ?? 0) + (d.pushes ?? 0), "held message goes", "held messages go")} now.` };
}

/** The real email, to the signed-in owner or manager only. */
export async function sendWrappedTest(seasonId: string): Promise<WrappedState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  if (!UUID.test(seasonId)) return { ok: false, message: "No season." };
  const { data, error } = await createClient().rpc("wrapped_send_test", { p_season_id: seasonId });
  if (error) return { ok: false, message: refusal(error) };
  const d = (data ?? {}) as { to_email?: string; classes?: number; sample?: boolean; offer_line?: boolean };
  // Build 5: the test shows the offer whenever the season has an offer set.
  // Build 6b: the test always shows sample figures, and the email says so.
  const offer = d.offer_line ? " It shows the offer box; a member gets that box only if they will see the offer in their Wrapped." : "";
  return {
    ok: true,
    message: `Sent to ${d.to_email}. It is the member email with sample figures (${d.classes ?? 12} classes), and it says so at the top. Each member gets their own number. To see one member's real email, use "Preview the email" below.${offer}`,
  };
}

/**
 * Build 6: Publish to coaches, Pause or Resume the coach version. Its own
 * state on the season: the member state is never read or changed by it.
 */
export async function setCoachWrappedStatus(
  seasonId: string, action: "publish" | "pause" | "resume", confirmEarly: boolean,
): Promise<WrappedState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  if (!UUID.test(seasonId)) return { ok: false, message: "No season." };
  const { data, error } = await createClient().rpc("wrapped_coach_set_status", {
    p_season_id: seasonId, p_action: action, p_confirm_early: confirmEarly,
  });
  if (error) return { ok: false, message: refusal(error) };
  const d = (data ?? {}) as { emails?: number; pushes?: number; held?: number };
  revalidatePath("/wrapped");
  const n = (v: number | undefined, one: string, many: string) => `${v ?? 0} ${(v ?? 0) === 1 ? one : many}`;
  if (action === "publish") {
    return { ok: true, message: `Published to coaches. ${n(d.emails, "email", "emails")} and ${n(d.pushes, "push", "pushes")} are on their way.` };
  }
  if (action === "pause") {
    return { ok: true, message: `Paused for coaches. No coach can see Wrapped now. ${n(d.held, "waiting message is", "waiting messages are")} held.` };
  }
  return { ok: true, message: `Resumed for coaches. Nobody is told twice. ${n((d.emails ?? 0) + (d.pushes ?? 0), "held message goes", "held messages go")} now.` };
}

/** Build 6: the real coach email, to the signed-in owner or manager only, with sample figures. */
export async function sendCoachWrappedTest(seasonId: string): Promise<WrappedState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  if (!UUID.test(seasonId)) return { ok: false, message: "No season." };
  const { data, error } = await createClient().rpc("wrapped_coach_send_test", { p_season_id: seasonId });
  if (error) return { ok: false, message: refusal(error) };
  const d = (data ?? {}) as { to_email?: string; classes?: number };
  return {
    ok: true,
    message: `Sent to ${d.to_email}. It is the coach email with sample figures (${d.classes ?? 24} classes), and it says so at the top. Each coach gets their own numbers. No coach was sent anything.`,
  };
}

/** One group of settings at a time; only that group's keys are sent. */
export async function saveWrappedSettings(_prev: WrappedState, fd: FormData): Promise<WrappedState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const seasonId = String(fd.get("season_id") ?? "");
  const group = String(fd.get("group") ?? "");
  if (!UUID.test(seasonId)) return { ok: false, message: "No season." };
  const ids = (name: string) => fd.getAll(name).map(String).filter((x) => UUID.test(x));
  const one = (name: string) => { const v = String(fd.get(name) ?? ""); return UUID.test(v) ? v : null; };
  const int = (name: string) => { const v = String(fd.get(name) ?? "").trim(); return v === "" ? null : Number(v); };

  let fields: Record<string, unknown>;
  if (group === "thanks") {
    fields = { thanks_body: String(fd.get("thanks_body") ?? ""), thanks_from: String(fd.get("thanks_from") ?? "") };
  } else if (group === "offer") {
    const pct = int("offer_pct"), hours = int("offer_hours");
    if (pct != null && (!Number.isInteger(pct) || pct < 1 || pct > 100)) return { ok: false, message: "The offer is a percent from 1 to 100." };
    if (hours != null && (!Number.isInteger(hours) || hours < 1 || hours > 720)) return { ok: false, message: "The offer lasts from 1 to 720 hours." };
    fields = { offer_pct: pct, offer_hours: hours, offer_plan_ids: ids("offer_plan_ids") };
  } else if (group === "goal") {
    fields = { goal_plan_1: one("goal_plan_1"), goal_plan_2: one("goal_plan_2"), goal_plan_3: one("goal_plan_3") };
  } else if (group === "badge") {
    fields = { badge_plan_ids: ids("badge_plan_ids") };
  } else {
    return { ok: false, message: "Nothing to save." };
  }

  const { data, error } = await createClient().rpc("wrapped_save_settings", { p_season_id: seasonId, p_fields: fields as never });
  if (error) return { ok: false, message: refusal(error) };
  const changed = ((data ?? {}) as { changed?: string[] }).changed ?? [];
  revalidatePath("/wrapped");
  return { ok: true, message: changed.length ? "Saved." : "Nothing changed." };
}

/**
 * The studio's own heading font, regular and italic. The files go to a private
 * bucket (never the repo); wrapped_set_font records their paths and refuses
 * without the licence tick. A file left empty keeps the one already there.
 */
export async function saveWrappedFont(_prev: WrappedState, fd: FormData): Promise<WrappedState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  if (fd.get("licence") !== "on") {
    return { ok: false, message: 'Tick "I confirm our licence covers use in this app" first.' };
  }
  const supabase = createClient();
  const { data: cur } = await supabase.from("wrapped_fonts")
    .select("regular_path, italic_path").eq("studio_id", ctx.studioId).maybeSingle();

  const stamp = Date.now();
  const uploaded: string[] = [];
  const put = async (name: "regular" | "italic"): Promise<{ path: string | null; error?: string }> => {
    const file = fd.get(name) as File | null;
    if (!file || file.size === 0) return { path: null };
    const ext = (file.name.split(".").pop() ?? "").toLowerCase();
    if (!FONT_EXT.includes(ext)) return { path: null, error: "A font file is woff2, otf or ttf." };
    if (file.size > 2_097_152) return { path: null, error: "A font file can be up to 2 MB." };
    const path = `${ctx.studioId}/${stamp}-${name}.${ext}`;
    const up = await supabase.storage.from(FONT_BUCKET).upload(path, file, {
      contentType: `font/${ext}`, cacheControl: "31536000, immutable", upsert: false,
    });
    if (up.error) {
      return { path: null, error: /row-level security|Unauthorized|denied/i.test(up.error.message)
        ? "Only owners and managers upload the font." : up.error.message };
    }
    uploaded.push(path);
    return { path };
  };
  const regular = await put("regular");
  const italic = regular.error ? { path: null } : await put("italic");
  const failed = regular.error ?? (italic as { error?: string }).error;
  if (failed) {
    if (uploaded.length) await supabase.storage.from(FONT_BUCKET).remove(uploaded);
    return { ok: false, message: failed };
  }
  if (!regular.path && !italic.path) return { ok: false, message: "Choose a font file first." };

  const { data, error } = await supabase.rpc("wrapped_set_font", {
    p_studio_id: ctx.studioId,
    p_regular_path: (regular.path ?? cur?.regular_path ?? null) as string,
    p_italic_path: (italic.path ?? cur?.italic_path ?? null) as string,
    p_confirmed: true,
  });
  if (error) {
    if (uploaded.length) await supabase.storage.from(FONT_BUCKET).remove(uploaded);
    return { ok: false, message: refusal(error) };
  }
  const d = (data ?? {}) as { old_regular?: string | null; old_italic?: string | null };
  const stale = [regular.path ? d.old_regular : null, italic.path ? d.old_italic : null]
    .filter((x): x is string => typeof x === "string" && x.length > 0);
  if (stale.length) await supabase.storage.from(FONT_BUCKET).remove(stale);
  revalidatePath("/wrapped");
  return { ok: true, message: "Font saved. It loads only inside Wrapped." };
}

export async function removeWrappedFont(_prev: WrappedState, _fd: FormData): Promise<WrappedState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("wrapped_set_font", {
    p_studio_id: ctx.studioId, p_regular_path: null as never, p_italic_path: null as never, p_confirmed: false,
  });
  if (error) return { ok: false, message: refusal(error) };
  const d = (data ?? {}) as { old_regular?: string | null; old_italic?: string | null };
  const stale = [d.old_regular, d.old_italic].filter((x): x is string => typeof x === "string" && x.length > 0);
  if (stale.length) await supabase.storage.from(FONT_BUCKET).remove(stale);
  revalidatePath("/wrapped");
  return { ok: true, message: "Font removed. Wrapped headings use Instrument Serif." };
}
