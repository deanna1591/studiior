"use server";

import { capCents } from "@/lib/ai-usage";
import { parseSchoolList } from "@/lib/student-id-words";
import { bestieHeadsupHour } from "@/lib/bestie";
import { guestPassesPayload, friendSavedMessage } from "@/lib/guest-settings";
import { normaliseDeskPayMode } from "@/lib/desk-pay-mode";
import { revalidatePath } from "next/cache";
import { addressLine, mergeAddress } from "@/lib/location-address";
import type { Json } from "@/lib/database.types";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";
import { clampInt, cutoffMinutes } from "@/lib/booking-rules";
import { parseFingerprints, isPackageId, isTeamId } from "@/lib/well-known";
import { isAppStoreUrl, isGooglePlayUrl, bannerNameOk } from "@/lib/app-banner";

export type HorizonResult =
  | { ok: true; days: number; cutoff: string; deleted: number; created: number;
      kept_edited: number; kept_manual: number; furthest_now: string | null }
  | { ok: false; requires_confirmation: true; days: number; cutoff: string;
      scheduled_now: number; furthest_now: string | null; will_delete: number;
      kept_edited: number; kept_manual: number }
  | { ok: false; reason: "members_booked_beyond_horizon"; days: number; cutoff: string;
      hint: string; blocked: { occurrence_id: string; name: string; local: string; booked: number }[] };

export type SettingsState = { error: string } | { result: HorizonResult } | null;

const say = (m: string) =>
  /PT403/.test(m) ? "Only owners and managers change how far ahead the timetable runs."
  : /PT422/.test(m) ? m.replace(/^.*?:\s*/, "")
  : m;

async function horizon(fd: FormData, confirm: boolean): Promise<SettingsState> {
  const ctx = await getStaffContext();
  if (!ctx) return { error: "You are not signed in." };
  const days = Number(String(fd.get("days") ?? "").trim());
  if (!Number.isFinite(days)) return { error: "Give a number of days." };

  const supabase = createClient();
  const { data, error } = await supabase.rpc("set_occurrence_horizon", {
    p_studio_id: ctx.studioId, p_days: Math.floor(days), p_confirm: confirm,
  });
  if (error) return { error: say(error.message) };
  if (confirm) {
    revalidatePath("/settings"); revalidatePath("/schedule"); revalidatePath("/");
  }
  return { result: data as unknown as HorizonResult };
}

/** Says what it would remove and writes nothing. */
export async function previewHorizon(_prev: SettingsState, fd: FormData) {
  return horizon(fd, false);
}

/**
 * The second, deliberate press — and it re-runs rather than replaying.
 *
 * Between the two presses somebody may have booked a class the preview said was
 * empty, and deleting it then would be exactly the silent loss the refusal
 * exists to prevent.
 */
export async function applyHorizon(_prev: SettingsState, fd: FormData) {
  return horizon(fd, true);
}

export type PlainState = { ok: boolean; message: string } | null;

/**
 * Decision 14(d) — the studio's stated opening date. Blank clears it and the
 * inference in (c) takes over. When set, it overrides the inference: until this
 * date member health reads insufficient_history and no convert/keep/retention
 * mail or tasks go out. A plain YYYY-MM-DD, or null.
 */
export async function saveOpeningDate(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const raw = String(fd.get("opened_on") ?? "").trim();
  let value: string | null = null;
  if (raw !== "") {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(raw)) return { ok: false, message: "Give the opening date as YYYY-MM-DD, or leave it blank." };
    value = raw;
  }

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ opened_on: value })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/studio"); revalidatePath("/");
  return {
    ok: true,
    message: value
      ? `Saved. Until ${value}, members read as new and no convert, keep or retention emails or tasks are sent.`
      : "Saved. Opening date cleared — it's inferred from your first attended class again.",
  };
}

/**
 * Decision 44 — the studio's one opening window. Optional: Clear sets both null
 * and nothing is flagged anywhere. When set, a class that STARTS outside
 * [open, close] is warned about at creation and on a drag — never blocked. The
 * CHECK constraint enforces both-or-neither and open < close; this validates the
 * same so the studio gets a sentence rather than a raw constraint error.
 */
export async function saveOpeningHours(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const supabase = createClient();

  if (String(fd.get("intent") ?? "") === "clear") {
    const { data, error } = await supabase.from("studio_settings")
      .update({ open_time: null, close_time: null })
      .eq("studio_id", ctx.studioId).select("studio_id");
    if (error) return { ok: false, message: error.message };
    if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
    revalidatePath("/settings"); revalidatePath("/schedule");
    return { ok: true, message: "Opening hours cleared — nothing is flagged now." };
  }

  const open = String(fd.get("open_time") ?? "").trim();
  const close = String(fd.get("close_time") ?? "").trim();
  if (!open || !close) return { ok: false, message: "Set both an opening and a closing time, or press Clear." };
  if (open >= close) return { ok: false, message: "The opening time has to be before the closing time." };

  const { data, error } = await supabase.from("studio_settings")
    .update({ open_time: open, close_time: close })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) {
    return { ok: false, message: /opening_hours_ck/.test(error.message)
      ? "The opening time has to be before the closing time." : error.message };
  }
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings"); revalidatePath("/schedule");
  return { ok: true, message: "Saved. Classes that start outside these hours are flagged when you create them." };
}

/**
 * The two timing settings migrations 066 and 067 added, which had the same
 * problem this screen exists to fix: a column with a default and nowhere to
 * change it.
 */
export async function saveTiming(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const due = Number(String(fd.get("availability_due_day") ?? ""));
  const esc = Number(String(fd.get("week_confirm_escalate_days") ?? ""));
  if (!Number.isFinite(due) || due < 1 || due > 28) {
    return { ok: false, message: "The due day has to be between 1 and 28 — February has to have it too." };
  }
  if (!Number.isFinite(esc) || esc < 1 || esc > 14) {
    return { ok: false, message: "The escalation window has to be between 1 and 14 days." };
  }

  const supabase = createClient();
  // A refused UPDATE returns no rows rather than an error, so "saved" with
  // nothing written is the failure to guard against.
  const { data, error } = await supabase.from("studio_settings")
    .update({
      availability_due_day: Math.floor(due),
      week_confirm_escalate_days: Math.floor(esc),
      // Off by default (142): a checkbox absent from the form data is off.
      week_confirm_enabled: String(fd.get("week_confirm_enabled") ?? "") === "on",
      availability_reminders_enabled: String(fd.get("availability_reminders_enabled") ?? "") === "on",
    })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) {
    return { ok: false, message: "Nothing was saved. Owners and managers only." };
  }
  revalidatePath("/settings"); revalidatePath("/availability");
  return { ok: true, message: "Saved." };
}

/**
 * Decision 22's switches and the per-tier settings they gate.
 *
 * Eleven columns that had a default and nowhere to change it — the same shape as
 * the occurrence horizon, which is why one studio was carrying 1,421 open
 * classes nobody had agreed to teach. Off by default, so a studio that never
 * opens this panel sees no change anywhere.
 */
export async function saveGuarantees(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const on = (k: string) => String(fd.get(k) ?? "") === "on";
  const int = (k: string) => Number(String(fd.get(k) ?? ""));
  // Money is entered in whole units and stored in cents. Never floats, and
  // rounded once here rather than in three places downstream.
  const cents = (k: string) => Math.round(Number(String(fd.get(k) ?? "")) * 100);

  const guarantees = on("guarantees_enabled");
  const flex = on("flex_enabled");
  const coreMin = int("core_min_bookings");
  const coreCut = int("core_cutoff_hours");
  // The holding fee is a PAIR of alternatives, and EITHER half may be blank:
  // a percentage of base, a flat amount, or both (flat wins). Blank pct means
  // null — "no percentage", the mirror of a null flat — not zero, and not a
  // value the field forces. The only thing refused is both blank at once, and
  // only when guarantees is on (below).
  const corePctRaw = String(fd.get("core_unmet_pay_pct") ?? "").trim();
  const corePct = corePctRaw === "" ? null : Number(corePctRaw);
  // A FLAT slot-holding amount (whole units -> cents). Blank means null.
  const coreFlatRaw = String(fd.get("core_unmet_pay_flat") ?? "").trim();
  const coreFlat = coreFlatRaw === "" ? null : Math.round(Number(coreFlatRaw) * 100);
  const flexMin = int("flex_min_bookings");
  const mode = String(fd.get("flex_deadline_mode") ?? "previous_day_at");
  const flexTime = String(fd.get("flex_deadline_time") ?? "20:00");
  const flexHours = int("flex_deadline_hours");
  const unmet = cents("flex_unmet_pay");
  const standby = cents("flex_standby_pay");
  const adjacency = int("adjacency_minutes");
  // Decision 95: how many hours before the flex cut-off the last rescue email goes.
  const rescueHrsRaw = int("flex_rescue_hours_before");
  const rescueHrs = Number.isFinite(rescueHrsRaw) ? Math.min(72, Math.max(0, Math.floor(rescueHrsRaw))) : 3;
  // Decision 154: the nudge switch and the hour it goes, the day before class.
  const nudgeOn = on("flex_nudge_enabled");
  const nudgeHourRaw = int("flex_nudge_hour");
  const nudgeHour = Number.isFinite(nudgeHourRaw) ? Math.min(23, Math.max(0, Math.floor(nudgeHourRaw))) : 12;

  const bad =
    !Number.isFinite(coreMin) || coreMin < 0 ? "A core minimum cannot be negative."
    : !Number.isFinite(coreCut) || coreCut < 0 ? "A cutoff cannot be negative."
    // The percentage is validated only when it is given — blank is allowed and
    // means null, so long as the flat is set (checked below).
    : corePct !== null && (!Number.isFinite(corePct) || corePct < 0 || corePct > 100)
      ? "The holding rate is a percentage between 0 and 100."
    : coreFlat !== null && (!Number.isFinite(coreFlat) || coreFlat < 0)
      ? "A flat holding fee cannot be negative."
    // The pair: at least one half must be set, and only when guarantees is on —
    // with it off nothing reads either, and the collapsed panel posts whatever
    // was stored (which may be two nulls for a studio that never set core).
    : guarantees && corePct === null && coreFlat === null
      ? "Set a holding fee when it does not run — a percentage of base, a flat amount, or both. A flat amount wins where you set one."
    : !Number.isFinite(flexMin) || flexMin < 0 ? "A flex minimum cannot be negative."
    : mode === "hours_before" && (!Number.isFinite(flexHours) || flexHours < 0)
      ? "A flex cutoff in hours cannot be negative."
    : mode === "previous_day_at" && !/^\d{2}:\d{2}/.test(flexTime)
      ? "Pick the time of day the flex cutoff falls."
    : !Number.isFinite(unmet) || unmet < 0 ? "Unmet pay cannot be negative."
    : !Number.isFinite(standby) || standby < 0 ? "Standby pay cannot be negative."
    : !Number.isFinite(adjacency) || adjacency < 0 || adjacency > 1440
      ? "Adjacency is a gap in minutes, up to a day."
    : null;
  if (bad) return { ok: false, message: bad };

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({
      guarantees_enabled: guarantees,
      flex_enabled: flex,
      core_min_bookings: Math.floor(coreMin),
      core_cutoff_hours: Math.floor(coreCut),
      core_unmet_pay_pct: corePct === null ? null : Math.floor(corePct),
      core_unmet_pay_cents: coreFlat,
      flex_min_bookings: Math.floor(flexMin),
      flex_deadline_mode: mode,
      flex_deadline_time: `${flexTime.slice(0, 5)}:00`,
      flex_deadline_hours: Math.floor(Number.isFinite(flexHours) ? flexHours : 12),
      flex_unmet_pay_cents: unmet,
      flex_standby_pay_cents: standby,
      flex_rescue_hours_before: rescueHrs,
      flex_nudge_enabled: nudgeOn,
      flex_nudge_hour: nudgeHour,
      adjacency_minutes: Math.floor(adjacency),
    })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) {
    return { ok: false, message: "Nothing was saved. Owners and managers only." };
  }
  revalidatePath("/settings"); revalidatePath("/schedule"); revalidatePath("/series");
  return {
    ok: true,
    message: !guarantees && !flex
      ? "Saved. Both switches are off, so no class is evaluated and nothing is owed for one not running."
      : "Saved.",
  };
}

/**
 * Decision 24: the seat-cap switch.
 *
 * One checkbox and nothing else — the caps themselves are per plan. Turning it
 * off does NOT clear the plans' numbers: a studio that switches off for a month
 * and back on should find its configuration where it left it, and wiping a
 * dozen carefully chosen limits because somebody unticked a box would be the
 * expensive kind of tidy.
 */
export async function saveSeatCaps(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const on = String(fd.get("seat_caps_enabled") ?? "") === "on";

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ seat_caps_enabled: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  // A refused UPDATE does not raise — the row simply goes invisible and
  // PostgREST answers 200 with an empty array.
  if (!data?.length) {
    return { ok: false, message: "Nothing was saved. Owners and managers only." };
  }

  revalidatePath("/settings"); revalidatePath("/plans");
  return {
    ok: true,
    message: on
      ? "Saved. Set a limit on each plan that needs one — the rest stay unlimited."
      : "Saved. Limits are no longer applied, and the numbers on your plans are untouched.",
  };
}

export async function saveChallenges(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const on = String(fd.get("challenges_enabled") ?? "") === "on";

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ challenges_enabled: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };

  revalidatePath("/settings"); revalidatePath("/");
  return {
    ok: true,
    message: on
      ? "Saved. Challenges is now in your menu — create one and members can join it."
      : "Saved. Challenges is hidden. Any that are still running keep going for the members in them.",
  };
}

export async function savePayFrequency(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const mode = String(fd.get("pay_period_mode") ?? "fortnightly");
  const secondRaw = Number(fd.get("pay_period_second_day") ?? 16);
  const second = Math.min(28, Math.max(2, Math.round(Number.isFinite(secondRaw) ? secondRaw : 16)));
  // weekly/fortnightly also drive pay_period_days so the days-based engine and
  // the mode agree; monthly/semimonthly ignore days.
  const days = mode === "weekly" ? 7 : mode === "fortnightly" ? 14 : undefined;

  // Decision 31: the settle rule is ONE of three shapes. Exactly one column is
  // set (or neither), which is what the CHECK enforces — never both.
  const shape = String(fd.get("settle_shape") ?? "none");
  let settleDow: number | null = null;
  let settleOffset: number | null = null;
  if (shape === "weekday") {
    const dowRaw = String(fd.get("pay_settle_dow") ?? "").trim();
    settleDow = dowRaw === "" ? null : Math.min(6, Math.max(0, Math.round(Number(dowRaw))));
  } else if (shape === "offset") {
    const offRaw = String(fd.get("pay_settle_offset_days") ?? "").trim();
    settleOffset = offRaw === "" ? null : Math.min(31, Math.max(0, Math.round(Number(offRaw))));
  }

  // pay_period_anchor only means anything for weekly/fortnightly (which day the
  // cycle turns on); cleared for monthly/semimonthly, which don't need it.
  const anchorRaw = String(fd.get("pay_period_anchor") ?? "").trim();
  const anchor = (mode === "weekly" || mode === "fortnightly") && anchorRaw !== "" ? anchorRaw : null;

  const supabase = createClient();
  const base = {
    pay_period_mode: mode, pay_period_second_day: second,
    pay_settle_dow: settleDow, pay_settle_offset_days: settleOffset,
    pay_period_anchor: anchor,
  };
  const patch = days ? { ...base, pay_period_days: days } : base;
  const { data, error } = await supabase.from("studio_settings").update(patch)
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/payroll");
  return { ok: true, message: "Saved. Periods created from here on use the new frequency." };
}

/**
 * Decision 31 / migration 083: the conversion bonus configuration. Attribution
 * is fixed to the member's FIRST-EVER class (Decision 22) and never written from
 * here — last-class attribution rewards whoever taught the day a card cleared.
 * Off writes enabled=false and leaves nothing behind (the all_off canary).
 */
export async function saveConversion(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const enabled = fd.get("conversion_bonus_enabled") === "on";
  const amountRaw = Number(fd.get("conversion_bonus_amount") ?? 0); // whole currency units
  const cents = Math.max(0, Math.round((Number.isFinite(amountRaw) ? amountRaw : 0) * 100));
  const windowRaw = Number(fd.get("conversion_window_days") ?? 30);
  const windowDays = Math.min(365, Math.max(1, Math.round(Number.isFinite(windowRaw) ? windowRaw : 30)));

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings").update({
    conversion_bonus_enabled: enabled,
    conversion_bonus_cents: cents,
    conversion_window_days: windowDays,
  }).eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/payroll");
  return { ok: true, message: enabled ? "Saved. The conversion bonus is on." : "Saved. The conversion bonus is off." };
}

export async function saveGuestPasses(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  // Decision 90 (c): one switch; the retired members-only column is not written.
  const payload = guestPassesPayload(fd);
  const on = payload.guest_passes_enabled;

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update(payload)
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };

  revalidatePath("/settings"); revalidatePath("/");
  return {
    ok: true,
    message: friendSavedMessage(on),
  };
}

/**
 * Decision 24's peak switch. One checkbox; the windows are their own form, and
 * the allowances live on each plan.
 */
export async function savePeakSwitch(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("peak_allowance_enabled") ?? "") === "on";

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ peak_allowance_enabled: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };

  revalidatePath("/settings"); revalidatePath("/plans");
  return {
    ok: true,
    message: on
      ? "Saved. Mark your busy hours below, then set an allowance on an unlimited plan."
      : "Saved. Peak hours are no longer applied, and the windows you drew are untouched.",
  };
}

/**
 * Add a window, optionally to every day at once — which is the normal case. A
 * studio's rush hours are the same Monday to Friday and typing them seven times
 * is how somebody decides not to bother, the same argument as the availability
 * editor's copy-to-days.
 */
export async function addPeakWindow(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const from = String(fd.get("starts_at") ?? "").slice(0, 5);
  const to = String(fd.get("ends_at") ?? "").slice(0, 5);
  if (!/^\d{2}:\d{2}$/.test(from) || !/^\d{2}:\d{2}$/.test(to)) {
    return { ok: false, message: "Give a start and an end time." };
  }
  if (to <= from) {
    return { ok: false, message: "A window has to end after it starts. Hours that run past midnight are two windows, one on each day." };
  }

  const every = String(fd.get("every_day") ?? "") === "on";
  const one = Number(String(fd.get("day_of_week") ?? "1"));
  const days = every ? [0, 1, 2, 3, 4, 5, 6] : [one];
  if (days.some((d) => !Number.isInteger(d) || d < 0 || d > 6)) {
    return { ok: false, message: "Pick a day." };
  }

  const supabase = createClient();
  const { error } = await supabase.from("peak_windows").insert(
    days.map((d) => ({
      studio_id: ctx.studioId, day_of_week: d,
      starts_at: `${from}:00`, ends_at: `${to}:00`,
    })),
  );
  if (error) {
    // The unique index, which exists to stop a double-clicked form rather than
    // to stop a studio having two windows in a day.
    if (error.code === "23505") {
      return { ok: false, message: "That window is already there." };
    }
    if (/row-level security/i.test(error.message) || error.code === "42501") {
      return { ok: false, message: "Only owners and managers set peak hours." };
    }
    return { ok: false, message: error.message };
  }
  revalidatePath("/settings");
  return { ok: true, message: "Added." };
}

export async function removePeakWindow(fd: FormData) {
  const ctx = await getStaffContext();
  if (!ctx) return;
  const supabase = createClient();
  await supabase.from("peak_windows").delete()
    .eq("id", String(fd.get("id") ?? "")).eq("studio_id", ctx.studioId);
  revalidatePath("/settings");
}

/**
 * Decision 24's suspension ladder and the peak reminder's lead time.
 *
 * Every number the ladder uses is here. The CHECK in migration 108 refuses a
 * ladder that does not make sense — suspending before warning, a window of nought
 * — and its message is a constraint name, so the sane cases are caught here and
 * the constraint stays as the wall behind them.
 */
export async function saveSuspension(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const on = String(fd.get("suspension_enabled") ?? "") === "on";
  const int = (k: string) => Number(String(fd.get(k) ?? ""));
  const window_ = int("suspension_window_days");
  const warn = int("suspension_warn_at");
  const at = int("suspension_at");
  const days = int("suspension_days");
  const repeat = int("suspension_repeat_days");
  const lead = int("peak_cutoff_reminder_minutes");

  const bad =
    !Number.isFinite(lead) || lead < 0 || lead > 2880
      ? "The reminder is a number of minutes, up to two days. Nought switches it off."
    : !on ? null
    : !Number.isFinite(window_) || window_ < 1 || window_ > 365
      ? "The window is a number of days, up to a year."
    : !Number.isFinite(warn) || warn < 1 ? "Warn at the first infraction or later."
    : !Number.isFinite(at) || at <= warn
      ? "Suspending has to come after warning, or the warning never happens."
    : !Number.isFinite(days) || days < 1 || days > 365
      ? "A suspension lasts between a day and a year."
    : !Number.isFinite(repeat) || repeat < 1 || repeat > 365
      ? "A repeat suspension lasts between a day and a year."
    : null;
  if (bad) return { ok: false, message: bad };

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({
      suspension_enabled: on,
      peak_cutoff_reminder_minutes: Math.floor(lead),
      ...(on
        ? {
            suspension_window_days: Math.floor(window_),
            suspension_warn_at: Math.floor(warn),
            suspension_at: Math.floor(at),
            suspension_days: Math.floor(days),
            suspension_repeat_days: Math.floor(repeat),
          }
        : {}),
    })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };

  revalidatePath("/settings"); revalidatePath("/members");
  return {
    ok: true,
    message: on
      ? "Saved. Absentees will be marked from now on, and nothing reaches back into history."
      : "Saved. Nobody is suspended and no new infractions are recorded. The ones already on file are kept.",
  };
}

/**
 * Decision 25. The switch goes through set_publication_enabled() rather than a
 * plain UPDATE, because turning it on has to publish this month and any month
 * members have already booked into AT ONCE — hiding those would be the
 * "unpublish" this feature refuses to offer, arriving by the back door. The
 * function says what it published and the message repeats it.
 */
export async function savePublication(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("publication_enabled") ?? "") === "on";

  const supabase = createClient();
  const { data, error } = await supabase.rpc("set_publication_enabled", {
    p_studio_id: ctx.studioId, p_enabled: on,
  });
  if (error) return { ok: false, message: error.message };

  const r = data as { enabled: boolean; auto_published: { label: string; why: string }[] } | null;
  const auto = r?.auto_published ?? [];
  revalidatePath("/settings");
  revalidatePath("/publish");
  revalidatePath("/", "layout");
  if (!on) return { ok: true, message: "Publication is off. Every month is live as soon as it is made, as before." };
  if (auto.length === 0) {
    return { ok: true, message: "Publication is on. Nothing is published yet — members cannot book until you publish a month." };
  }
  return {
    ok: true,
    message: "Publication is on. Published straight away: " +
      auto.map((m) => `${m.label} (${m.why})`).join("; ") +
      ". Nothing was emailed for those — instructors have had them on their schedule all along.",
  };
}

/**
 * G — carry-forward on silence, and the roster deadline. Off by default; a
 * studio that never turns it on is untouched. The deadline is the number of
 * days after an instructor is notified that silence begins to carry.
 */
/**
 * Claiming (migration 149): instructors claim open classes and staff approve,
 * instead of staff assigning a roster to confirm. Per tenant, off by default.
 *
 * NO forced publication. Claiming needs no reveal step — month_published() is
 * true when publication is off, so every open, future class is claimable — so
 * turning claiming on changes only this switch and the studio's default core
 * cap. A studio can run claiming with a rolling booking window, publication, or
 * neither, without this touching either.
 */
export async function saveClaiming(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const enabled = String(fd.get("claiming_enabled") ?? "") === "on";
  const capRaw = Number(fd.get("core_claim_default_cap") ?? 3);
  const cap = Math.min(50, Math.max(0, Math.round(Number.isFinite(capRaw) ? capRaw : 3)));

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ claiming_enabled: enabled, core_claim_default_cap: cap })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/instructors");
  revalidatePath("/instructor/shifts");
  return {
    ok: true,
    message: enabled
      ? `Saved. Instructors claim open classes and you approve them; core claims are capped at ${cap} a week by default.`
      : "Saved. Claiming is off — you assign the roster and instructors confirm it.",
  };
}

/**
 * Auto-accept cover (156). Per tenant, off by default. When on, a cover request
 * inside the cover-escalation window is filled by the first qualified instructor
 * to take it — no staff approval round — and staff are told who took it. Beyond
 * the window, staff approve as usual. Reuses the one escalation window (hours).
 */
export async function saveCover(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const enabled = String(fd.get("cover_auto_accept_enabled") ?? "") === "on";
  const hoursRaw = Number(fd.get("cover_escalation_hours") ?? 4);
  const hours = Math.min(72, Math.max(1, Math.round(Number.isFinite(hoursRaw) ? hoursRaw : 4)));

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ cover_auto_accept_enabled: enabled, cover_escalation_hours: hours })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/instructors");
  return {
    ok: true,
    message: enabled
      ? `Saved. A cover request within ${hours} hour${hours === 1 ? "" : "s"} of the class is taken by the first qualified instructor — you are told, not asked.`
      : `Saved. Cover requests wait for you to approve, however close the class.`,
  };
}

export async function saveCarryForward(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const enabled = String(fd.get("carry_forward_enabled") ?? "") === "on";
  const daysRaw = Number(fd.get("roster_confirm_days") ?? 5);
  const days = Math.min(31, Math.max(1, Math.round(Number.isFinite(daysRaw) ? daysRaw : 5)));

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ carry_forward_enabled: enabled, roster_confirm_days: days })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/instructors");
  return {
    ok: true,
    message: enabled
      ? `Saved. If an instructor says nothing for ${days} day${days === 1 ? "" : "s"} after being sent a roster, last month's is carried forward.`
      : "Saved. Carry-forward is off — a silent roster stays unstaffed until you fill it.",
  };
}

/**
 * Decision 30's switch — a new member's first class is free. Off by default; the
 * peak sub-setting defaults to allowed. Turning it off hides the offer and stops
 * new free bookings; anyone who already booked one keeps their free place, since
 * that booking is an ordinary comp seat that stands on its own.
 */
export async function saveHowToBuy(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const raw = String(fd.get("how_to_buy") ?? "").trim();
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ how_to_buy: raw || null })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };

  revalidatePath("/settings");
  return { ok: true, message: raw ? "Saved. Members see this under your plans." : "Saved. Members see the default." };
}

// Decision 67(b): the payee notice shown at the member checkout when online
// payments settle to an account under a different legal name. Blank = no line.
export async function savePayeeNotice(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const raw = String(fd.get("payee_notice_name") ?? "").trim().slice(0, 120);
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ payee_notice_name: raw || null })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };

  revalidatePath("/settings");
  return { ok: true, message: raw ? "Saved. Members see this at checkout." : "Saved. No processor line shows at checkout." };
}

// Decision 71: the booking window has ONE editor now — BookingRulesPanel on
// /settings/booking (saveBookingRules). The standalone saveBookingWindow /
// BookingWindowPanel was the duplicate on the old Timetable page and is removed.

export async function saveFreeFirst(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const on = String(fd.get("free_first_class_enabled") ?? "") === "on";
  const peak = String(fd.get("free_first_peak_allowed") ?? "") === "on";
  // Decision 30 amendment — grouped free classes. Blank = no limit / confirm on
  // booking (today's behaviour). The CHECK constraints (>0 and >=2) are the real
  // boundary; we normalise blanks to null here.
  const coreOnly = String(fd.get("free_first_core_only") ?? "") === "on";
  const capRaw = String(fd.get("free_first_seats_per_class") ?? "").trim();
  const confRaw = String(fd.get("free_first_confirm_at") ?? "").trim();
  const cap = capRaw === "" ? null : Math.trunc(Number(capRaw));
  const confirmAt = confRaw === "" ? null : Math.trunc(Number(confRaw));
  if (cap !== null && (!Number.isFinite(cap) || cap < 1))
    return { ok: false, message: "The free-seat cap must be a whole number of at least 1, or left blank." };
  if (confirmAt !== null && (!Number.isFinite(confirmAt) || confirmAt < 2))
    return { ok: false, message: "Confirm-at must be at least 2 people, or left blank to confirm on booking." };

  // Decision 103: the reservation fee (pesos -> minor units) and the applies-from date.
  const feeRaw = String(fd.get("free_first_reservation_fee") ?? "").trim();
  const feeCents = feeRaw === "" ? 0 : Math.round(Number(feeRaw) * 100);
  if (!Number.isFinite(feeCents) || feeCents < 0)
    return { ok: false, message: "The reservation fee must be 0 or more." };
  const fromRaw = String(fd.get("free_first_reservation_from") ?? "").trim();
  const reservationFrom = fromRaw === "" ? null : fromRaw;

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ free_first_class_enabled: on, free_first_peak_allowed: peak,
              free_first_core_only: coreOnly,
              free_first_seats_per_class: cap,
              free_first_confirm_at: confirmAt,
              free_first_reservation_fee_cents: feeCents,
              free_first_reservation_from: reservationFrom })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };

  revalidatePath("/settings"); revalidatePath("/");
  return {
    ok: true,
    message: on
      ? `Saved. A new member's first class is free${peak ? "" : " — except at peak times"}.`
      : "Saved. The free first class is off. Anyone already booked one keeps their place.",
  };
}

// Decision 34: publish a new waiver version (text, or an uploaded PDF). The
// guard is in set_waiver_version (manager-up); this relays and, for a PDF,
// stores the file in studio-branding and passes its sha256.
export async function saveWaiver(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const supabase = createClient();
  const requires = String(fd.get("requires_resign") ?? "") === "on";
  const format = String(fd.get("format") ?? "text");

  if (format === "pdf") {
    const file = fd.get("pdf") as File | null;
    if (!file || file.size === 0) return { ok: false, message: "Choose a PDF first." };
    if (file.type !== "application/pdf") return { ok: false, message: "That is not a PDF." };
    if (file.size > 5_000_000) return { ok: false, message: "That PDF is over 5 MB." };
    const bytes = Buffer.from(await file.arrayBuffer());
    const { createHash } = await import("crypto");
    const hash = createHash("sha256").update(bytes).digest("hex");
    const path = `${ctx.studioId}/waiver-${Date.now()}.pdf`;
    const up = await supabase.storage.from("studio-branding")
      .upload(path, bytes, { contentType: "application/pdf", upsert: false });
    if (up.error) return { ok: false, message: up.error.message };
    const { error } = await supabase.rpc("set_waiver_version", {
      p_studio_id: ctx.studioId, p_format: "pdf", p_body: undefined,
      p_storage_path: path, p_content_hash: hash, p_requires_resign: requires,
    });
    if (error) return { ok: false, message: error.message };
  } else {
    const body = String(fd.get("body") ?? "").trim();
    if (!body) return { ok: false, message: "The waiver text is empty." };
    const { error } = await supabase.rpc("set_waiver_version", {
      p_studio_id: ctx.studioId, p_format: "text", p_body: body,
      p_storage_path: undefined, p_content_hash: undefined, p_requires_resign: requires,
    });
    if (error) return { ok: false, message: error.message };
  }
  revalidatePath("/settings");
  return {
    ok: true,
    message: requires
      ? "New waiver published. Members will be asked to sign it again before booking."
      : "New waiver published. Existing signatures still stand.",
  };
}

// Decision 136: the primary location's address (street, landmark, city). The
// three keys are merged into the jsonb, so any other key already there stays.
export async function saveLocationAddress(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const field = (k: string) => String(fd.get(k) ?? "").trim().slice(0, 200);

  const supabase = createClient();
  const { data: loc, error: readError } = await supabase.from("locations")
    .select("id, address").eq("studio_id", ctx.studioId).eq("is_primary", true).maybeSingle();
  if (readError) return { ok: false, message: readError.message };
  if (!loc) return { ok: false, message: "This studio has no location to save an address on." };

  const address = mergeAddress(loc.address as Record<string, unknown> | null, {
    line1: field("line1"), landmark: field("landmark"), city: field("city"),
  });
  const { data, error } = await supabase.from("locations")
    .update({ address: address as Json | null }).eq("id", loc.id).eq("studio_id", ctx.studioId).select("id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/studio");
  return {
    ok: true,
    message: addressLine(address)
      ? "Saved. Emails and calendar invites now show this address."
      : "Saved. The address is cleared.",
  };
}

// Decision 33 amendment: the per-tenant switch for instructor booking alerts.
// Decision 35 — the geofence lives on the studio's primary location.
export async function saveLocationGeofence(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const numOrNull = (k: string) => {
    const v = String(fd.get(k) ?? "").trim();
    if (v === "") return null;
    const n = Number(v);
    return Number.isFinite(n) ? n : null;
  };
  const lat = numOrNull("latitude");
  const lng = numOrNull("longitude");
  if ((lat === null) !== (lng === null)) {
    return { ok: false, message: "Set both latitude and longitude, or leave both blank." };
  }
  if (lat !== null && (lat < -90 || lat > 90)) return { ok: false, message: "Latitude is between −90 and 90." };
  if (lng !== null && (lng < -180 || lng > 180)) return { ok: false, message: "Longitude is between −180 and 180." };
  const radius = Math.max(0, Math.floor(numOrNull("radius") ?? 200));
  const cap = Math.max(0, Math.floor(numOrNull("accuracy_cap") ?? 150));
  const requires = String(fd.get("requires_location") ?? "") === "on";

  const supabase = createClient();
  const { data, error } = await supabase.from("locations")
    .update({
      latitude: lat, longitude: lng,
      self_checkin_radius_m: radius, self_checkin_accuracy_cap_m: cap,
      self_checkin_requires_location: requires,
    })
    .eq("studio_id", ctx.studioId).eq("is_primary", true).select("id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/location"); revalidatePath("/");
  return {
    ok: true,
    message: lat === null
      ? (requires
          ? "Saved. With no coordinates and a location required, members check in at the desk."
          : "Saved. Location isn't required, so members can check in from their phone anywhere (trust-based).")
      : "Saved. Members can check in from their phone when they're at the studio.",
  };
}

export async function saveMessages(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("messages_enabled") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ messages_enabled: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return {
    ok: true,
    message: on
      ? "On. Members can message the studio, and you can reply from the Messages tab."
      : "Off. The Message-the-studio option is hidden from members.",
  };
}

export async function saveWebsiteChat(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("website_chat_enabled") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ website_chat_enabled: on })
    .eq("studio_id", ctx.studioId).select("studio_id, messages_enabled");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/studio");
  return {
    ok: true,
    message: on
      ? (data[0].messages_enabled
          ? "On. Paste the embed code into your website's footer and the chat button appears."
          : "On, but member messages are off, so the widget will refuse messages until you turn them on.")
      : "Off. The widget on your website now refuses messages.",
  };
}

export async function saveBookingAlerts(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("instructor_booking_alerts") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ instructor_booking_alerts: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return {
    ok: true,
    message: on
      ? "On. Instructors are told when a booking lands on or leaves their class."
      : "Off. Instructors are not emailed about bookings.",
  };
}

// Decision 39 — instructor class reminders (their week ahead + the evening
// before). Off by default; only reaches instructors with a login.
export async function saveClassReminders(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("instructor_class_reminders") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ instructor_class_reminders: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return {
    ok: true,
    message: on
      ? "On. Instructors with a login get their week on Sunday evening and a reminder the night before each day."
      : "Off. Instructors are not sent class reminders.",
  };
}

// Decision 38 — instructors confirm the classes the studio assigns them. Off by
// default; unconfirmed classes stay on the timetable.
export async function saveAssignmentConfirmations(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("assignment_confirmations") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ assignment_confirmations: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return {
    ok: true,
    message: on
      ? "On. Instructors are asked to confirm classes you assign them; unconfirmed classes stay on the timetable."
      : "Off. Instructors are not asked to confirm assignments.",
  };
}

// Decision 43 — automatic instructor assignment is a per-tenant switch, off by
// default. When off, materialising a series never auto-assigns; the owner
// assigns by hand from the Schedule.
export async function saveAutoAssign(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("auto_assign_open_classes") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ auto_assign_open_classes: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return {
    ok: true,
    message: on
      ? "On. New recurring classes are given an instructor automatically from their availability."
      : "Off. You assign each class from the Schedule.",
  };
}

// Decision 46 — "no stated availability means not available", a per-tenant
// switch, off by default. When on, the automatic assigners never place an
// instructor who has not told the studio when they can teach.
export async function saveRequireAvailability(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("assign_requires_availability") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ assign_requires_availability: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return {
    ok: true,
    message: on
      ? "On. An instructor is only assigned inside their stated availability; standing patterns now need an end date."
      : "Off. An instructor with no availability on file can be assigned anywhere.",
  };
}

export async function saveHideUnstaffed(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("hide_unstaffed_from_members") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ hide_unstaffed_from_members: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return {
    ok: true,
    message: on
      ? "On. A class with no instructor is hidden from members and the website until you assign someone."
      : "Off. Unstaffed classes are shown to members.",
  };
}

/**
 * Settings → Booking rules. The same three fields /welcome sets (window,
 * cancellation cut-off, waiver) plus the late-cancel-consumes-credit switch,
 * for a studio that already finished onboarding — so, unlike saveBookingBasics,
 * it does NOT touch onboarding_completed_at and does not redirect. The cut-off
 * is entered as hours + minutes and stored as total minutes.
 */
export async function saveBookingRules(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({
      booking_window_days: clampInt(fd.get("booking_window_days"), 30),
      cancellation_cutoff_minutes: cutoffMinutes(fd.get("cutoff_hours"), fd.get("cutoff_minutes")),
      require_waiver: fd.get("require_waiver") === "on",
      late_cancel_consumes_credit: fd.get("late_cancel_consumes_credit") === "on",
      // Decision 68: the check-in window the four-state class button opens and
      // closes against — minutes before the start it opens, minutes after it closes.
      checkin_opens_minutes_before: clampInt(fd.get("checkin_opens_minutes_before"), 60),
      checkin_closes_minutes_after: clampInt(fd.get("checkin_closes_minutes_after"), 30),
      // Decision 71 surfacing: booking closes N minutes before (0..1440), a
      // per-member forward cap (blank = null = no limit, else 1..100 — matching
      // the CHECKs in migration 20260832400000), and the waitlist toggle.
      booking_cutoff_minutes: Math.min(1440, clampInt(fd.get("booking_cutoff_minutes"), 30)),
      // Decision 129: the late flex cut-off, 0..720 (the CHECK); 0 turns it off.
      late_flex_cutoff_minutes: Math.min(720, clampInt(fd.get("late_flex_cutoff_minutes"), 60)),
      max_future_bookings: (() => {
        const raw = String(fd.get("max_future_bookings") ?? "").trim();
        if (raw === "") return null;
        const n = Math.floor(Number(raw));
        return Number.isFinite(n) ? Math.min(100, Math.max(1, n)) : null;
      })(),
      // Decision 73a: the unpaid-booking cap (blank = null = no limit, else
      // 0..100 — matching the CHECK in migration 20260832420000; 0 = pay before
      // every app booking).
      max_unpaid_bookings: (() => {
        const raw = String(fd.get("max_unpaid_bookings") ?? "").trim();
        if (raw === "") return null;
        const n = Math.floor(Number(raw));
        return Number.isFinite(n) ? Math.min(100, Math.max(0, n)) : null;
      })(),
      waitlist_enabled: fd.get("waitlist_enabled") === "on",
      // Decision 73 (c): pay at the desk is 'earned' (default; lost on a no-show
      // or late cancel) or 'first_visit_only' (one desk booking ever).
      desk_pay_mode: normaliseDeskPayMode(fd.get("desk_pay_mode")),
      // Decision 75a: mark any still-booked booking as a no-show at midnight
      // finalise_days_after (0..7) the class, independent of suspension.
      finalise_attendance: fd.get("finalise_attendance") === "on",
      finalise_days_after: Math.min(7, Math.max(0, clampInt(fd.get("finalise_days_after"), 1))),
    })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings"); revalidatePath("/");
  return { ok: true, message: "Saved." };
}

/**
 * Decision 35 §3 — re-mint the printed check-in code. A fresh slug, so the old
 * printout stops working. Manager-up (the DB function guards it too).
 */
export async function remintCheckinCode(_prev: PlainState, _fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const supabase = createClient();
  const { error } = await supabase.rpc("remint_checkin_slug", { p_studio_id: ctx.studioId });
  if (error) {
    return { ok: false, message: /PT403/.test(error.message) ? "Owners and managers only." : error.message };
  }
  revalidatePath("/settings/studio/checkin-code/print");
  return { ok: true, message: "New code minted. Re-print it — the old printout no longer works." };
}

/**
 * Decision 52a — store the per-tenant app-store identifiers (owner only, via the
 * studios RLS). Fingerprints are normalised (upper, comma-joined) through the
 * pure parseFingerprints; shapes are validated with the same helpers the DB
 * CHECK constraints use, so a bad value is a friendly message, not a raw error.
 */
export async function saveStoreApps(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const trimOrNull = (v: FormDataEntryValue | null) => {
    const s = String(v ?? "").trim();
    return s === "" ? null : s;
  };
  const pkg = trimOrNull(fd.get("android_package"));
  const team = (() => { const s = trimOrNull(fd.get("ios_team_id")); return s ? s.toUpperCase() : null; })();
  const bundle = trimOrNull(fd.get("ios_bundle_id"));
  const fpRaw = String(fd.get("android_sha256_fingerprints") ?? "");
  const fp = parseFingerprints(fpRaw);

  if (pkg && !isPackageId(pkg)) return { ok: false, message: "Android package name looks wrong — it should be like app.studiior.yourstudio." };
  if (bundle && !isPackageId(bundle)) return { ok: false, message: "iOS bundle ID looks wrong — it should be like app.studiior.yourstudio." };
  if (team && !isTeamId(team)) return { ok: false, message: "Apple Team ID should be 10 letters/numbers, e.g. ABCDE12345." };
  if (fp.invalid.length > 0) return { ok: false, message: `These fingerprints aren't valid SHA-256 values: ${fp.invalid.join(", ")}` };
  // Decision 130: the store links and the name on the banner. Blank clears.
  const appStoreUrl = trimOrNull(fd.get("app_store_url"));
  const googlePlayUrl = trimOrNull(fd.get("google_play_url"));
  const bannerName = trimOrNull(fd.get("app_banner_name"));
  if (appStoreUrl && !isAppStoreUrl(appStoreUrl)) return { ok: false, message: "The App Store link should start with https://apps.apple.com/" };
  if (googlePlayUrl && !isGooglePlayUrl(googlePlayUrl)) return { ok: false, message: "The Google Play link should start with https://play.google.com/" };
  if (bannerName && !bannerNameOk(bannerName)) return { ok: false, message: "The name on the banner can be up to 30 characters." };

  const { data, error } = await createClient().from("studios")
    .update({
      android_package: pkg,
      android_sha256_fingerprints: fp.valid.length ? fp.valid.join(",") : null,
      ios_team_id: team,
      ios_bundle_id: bundle,
      app_store_url: appStoreUrl,
      google_play_url: googlePlayUrl,
      app_banner_name: bannerName,
    })
    .eq("id", ctx.studioId).select("id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners only." };
  revalidatePath("/settings/store-apps");
  return { ok: true, message: "Saved." };
}

/**
 * Decision 71 — a post-onboarding editor for the studio NAME (owner only; the
 * studios RLS is owner-write, so a manager's update affects 0 rows and is told
 * "Owners only"). The member app address, time zone, currency and country stay
 * read-only here and are changed by contacting Studiior — the slug decides the
 * member host and the locale fields govern every day boundary, so neither is a
 * self-serve edit in V1.
 */
export async function saveStudioName(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const name = String(fd.get("name") ?? "").trim();
  if (!name) return { ok: false, message: "Give your studio a name." };

  const { data, error } = await createClient().from("studios")
    .update({ name }).eq("id", ctx.studioId).select("id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners only." };
  revalidatePath("/settings/studio"); revalidatePath("/");
  return { ok: true, message: "Saved." };
}

// Decision 142: the come back offer after a first class. Saved through the
// manager-only RPC, which validates and audits it.
export async function saveFirstClassOffer(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const enabled = String(fd.get("first_class_offer_enabled") ?? "") === "on";
  const kind = String(fd.get("first_class_offer_kind") ?? "percent") === "amount" ? "amount" : "percent";
  const pct = Math.trunc(Number(String(fd.get("first_class_offer_pct") ?? "15")));
  const amountRaw = String(fd.get("first_class_offer_amount_cents") ?? "").trim(); // whole pesos
  const amountCents = amountRaw === "" ? null : Math.round(Number(amountRaw) * 100);
  const hours = Math.trunc(Number(String(fd.get("first_class_offer_hours") ?? "72")));
  const custom = String(fd.get("custom_plans") ?? "") === "on";
  const planIds = custom ? fd.getAll("first_class_offer_plan_ids").map(String) : null;
  const supabase = createClient();
  const { data, error } = await supabase.rpc("first_class_offer_settings_save", {
    p_studio_id: ctx.studioId, p_enabled: enabled, p_kind: kind,
    p_pct: (kind === "percent" && Number.isFinite(pct) ? pct : null) as number,
    p_amount_cents: (kind === "amount" && amountCents != null && Number.isFinite(amountCents) ? amountCents : null) as number,
    p_plan_ids: planIds as string[], p_hours: (Number.isFinite(hours) ? hours : null) as number,
  });
  if (error) return { ok: false, message: error.code === "PT403" ? "Only owners and managers change this." : error.message };
  const r = data as { ok: boolean; message?: string } | null;
  if (!r?.ok) return { ok: false, message: r?.message ?? "Nothing was saved." };
  revalidatePath("/settings"); revalidatePath("/settings/memberships");
  return { ok: true, message: enabled ? "Saved. New first-timers will get the offer." : "Saved. The first class offer is off." };
}

// Decision 78a — the Convert-and-keep section: the convert-sequence switch, the
// intro offer (plan + window + exclusivity) and who retention tasks go to.
export async function saveConvertKeep(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };

  const on = String(fd.get("convert_sequence_enabled") ?? "") === "on";
  const keepOn = String(fd.get("keep_sequence_enabled") ?? "") === "on";
  const tasksOn = String(fd.get("retention_tasks_enabled") ?? "") === "on";
  const exclusive = String(fd.get("intro_offer_exclusive") ?? "") === "on";
  const planRaw = String(fd.get("intro_offer_plan_id") ?? "").trim();
  const plan = planRaw === "" ? null : planRaw;
  const daysRaw = String(fd.get("intro_offer_days") ?? "").trim();
  const days = daysRaw === "" ? 14 : Math.trunc(Number(daysRaw));
  if (!Number.isFinite(days) || days < 1 || days > 90)
    return { ok: false, message: "The intro window must be between 1 and 90 days." };
  const to = String(fd.get("retention_tasks_to") ?? "owner_manager");
  if (to !== "owner_manager" && to !== "front_desk")
    return { ok: false, message: "Tasks go to owners and managers, or to front desk." };
  if (exclusive && plan === null)
    return { ok: false, message: "Pick the intro offer plan before making it exclusive." };
  const aiOn = String(fd.get("ai_drafts_enabled") ?? "") === "on";
  const voiceRaw = String(fd.get("studio_voice") ?? "").trim();
  const voice = voiceRaw === "" ? null : voiceRaw.slice(0, 2000);
  const capRaw = String(fd.get("convert_book_first_daily_cap") ?? "").trim();
  const cap = capRaw === "" ? 30 : Math.trunc(Number(capRaw));
  if (!Number.isFinite(cap) || cap < 0 || cap > 1000)
    return { ok: false, message: "Book-your-free-class emails per night must be between 0 and 1000." };

  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ convert_sequence_enabled: on, keep_sequence_enabled: keepOn, retention_tasks_enabled: tasksOn,
              intro_offer_plan_id: plan, intro_offer_days: days,
              intro_offer_exclusive: exclusive, retention_tasks_to: to,
              ai_drafts_enabled: aiOn, studio_voice: voice,
              convert_book_first_daily_cap: cap })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };

  revalidatePath("/settings"); revalidatePath("/staff/retention"); revalidatePath("/");
  return {
    ok: true,
    message: on
      ? "Saved. New members who take a free class will get the convert sequence."
      : "Saved. The convert sequence is off — no sequence mail will go out.",
  };
}

// Decision 88(c) — the studio's BIR invoice details. Filled → members' payment
// downloads are BIR Service Invoices; left blank → plain receipts. Manager-up
// via the studio_settings RLS (an empty update = refused).
export async function saveInvoiceDetails(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const supabase = createClient();
  const t = (k: string) => String(fd.get(k) ?? "").trim();

  if (String(fd.get("intent") ?? "") === "clear") {
    const { data, error } = await supabase.from("studio_settings").update({
      invoice_registered_name: null, invoice_proprietor: null, invoice_tin: null,
      invoice_address: null, invoice_email: null, invoice_landline: null, invoice_mobile: null,
      invoice_atp_no: null, invoice_atp_date: null, invoice_series: null,
    }).eq("studio_id", ctx.studioId).select("studio_id");
    if (error) return { ok: false, message: error.message };
    if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
    revalidatePath("/settings/studio");
    return { ok: true, message: "Invoice details cleared — members get plain receipts now." };
  }

  const rateRaw = t("invoice_vat_rate");
  const rate = rateRaw === "" ? 12 : Number(rateRaw);
  if (!Number.isFinite(rate) || rate < 0 || rate > 100) {
    return { ok: false, message: "The VAT rate has to be a number between 0 and 100." };
  }
  const name = t("invoice_registered_name");
  const tin = t("invoice_tin");
  if (name && !tin) return { ok: false, message: "Add the VAT TIN too — an invoice needs it." };

  const { data, error } = await supabase.from("studio_settings").update({
    invoice_registered_name: name || null,
    invoice_proprietor: t("invoice_proprietor") || null,
    invoice_tin: tin || null,
    invoice_address: t("invoice_address") || null,
    invoice_email: t("invoice_email") || null,
    invoice_landline: t("invoice_landline") || null,
    invoice_mobile: t("invoice_mobile") || null,
    invoice_atp_no: t("invoice_atp_no") || null,
    invoice_atp_date: t("invoice_atp_date") || null,
    invoice_series: t("invoice_series") || null,
    invoice_vat_rate: rate,
  }).eq("studio_id", ctx.studioId).select("studio_id");
  if (error) {
    return { ok: false, message: /invoice_vat_rate_ck/.test(error.message)
      ? "The VAT rate has to be a number between 0 and 100." : error.message };
  }
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings/studio");
  return { ok: true, message: name
    ? "Saved. Members now download a BIR service invoice."
    : "Saved. Leave the registered name blank to keep plain receipts." };
}

// Decision 108: the per-studio daily check email switch (Settings → Notifications).
/** Decision 112 — weekly campaigns by audience. Off by default. Turning it on
 *  creates the three starting audiences if the studio has none yet. */
export async function saveWeeklyCampaigns(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("weekly_campaigns_enabled") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ weekly_campaigns_enabled: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  if (on) await supabase.rpc("ensure_campaign_defaults", { p_studio_id: ctx.studioId });
  revalidatePath("/settings");
  revalidatePath("/campaigns");
  return { ok: true, message: on
    ? "Weekly campaigns are on. Review your audiences on the Campaigns page."
    : "Weekly campaigns turned off." };
}

export async function saveDailyCheck(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("daily_check_enabled") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ daily_check_enabled: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  // Decision 138: the email is the morning summary.
  return { ok: true, message: on ? "The owner gets the morning summary at 7:00 each morning." : "Morning summary email turned off." };
}

// Decision 150: the monthly AI cap. ai_cap_set refuses anyone but the owner.
export async function saveAiCap(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const cents = capCents(fd.get("cap"));
  if (cents === null) return { ok: false, message: "Type an amount from 0 to 100, like 20 or 12.50." };
  const { error } = await createClient().rpc("ai_cap_set", { p_studio_id: ctx.studioId, p_cap_cents: cents });
  if (error) return { ok: false, message: error.message };
  revalidatePath("/settings");
  revalidatePath("/");
  return { ok: true, message: cents === 0 ? "AI is off. The app shows its own wording." : `The AI cap is $${(cents / 100).toFixed(2)} a month.` };
}

// Decision 110: gift cards — the on/off switch, the suggested amounts (major
// units in the form, stored as minor-unit presets), and the minimum.
export async function saveGift(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("gift_enabled") ?? "") === "on";
  const presets = String(fd.get("gift_presets") ?? "")
    .split(",")
    .map((s) => Math.round(Number(s.trim()) * 100))
    .filter((n) => Number.isFinite(n) && n > 0);
  const minMajor = Number(String(fd.get("gift_min") ?? "").trim());
  const minCents = Number.isFinite(minMajor) && minMajor > 0 ? Math.round(minMajor * 100) : 50000;
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({
      gift_enabled: on,
      gift_min_cents: minCents,
      // Decision 110(a): Apple Pay on the gift session only once verified.
      gift_apple_pay_verified: String(fd.get("gift_apple_pay_verified") ?? "") === "on",
      ...(presets.length ? { gift_presets: presets } : {}),
    })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return { ok: true, message: on ? "Gift cards are on. The public page is at your member site under /gift." : "Gift cards turned off." };
}

// Decision 151, build 1: Bestie Pass. The switch, the two buying dates, the two
// per-student prices (whole units in the form, cents stored) and the date
// student verification runs to. A paid group keeps the price it paid.
export async function saveBestie(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("bestie_enabled") ?? "") === "on";
  const day = (k: string) => {
    const v = String(fd.get(k) ?? "").trim();
    return /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null;
  };
  const cents = (k: string) => {
    const n = Number(String(fd.get(k) ?? "").trim());
    return Number.isFinite(n) && n > 0 ? Math.round(n * 100) : null;
  };
  const startsOn = day("bestie_starts_on");
  const endsOn = day("bestie_ends_on");
  const price2 = cents("bestie_price_2");
  const price3 = cents("bestie_price_3plus");
  if (price2 === null || price3 === null) return { ok: false, message: "Enter both prices as whole amounts above zero." };
  if (startsOn && endsOn && endsOn < startsOn) return { ok: false, message: "The last day on sale is before the first day." };
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({
      bestie_enabled: on,
      bestie_starts_on: startsOn,
      bestie_ends_on: endsOn,
      bestie_price_pair_cents: price2,
      bestie_price_group_cents: price3,
      bestie_verify_until: day("bestie_verify_until"),
      // Build 5 (8 (a)): one school per line, in the order entered.
      bestie_schools: parseSchoolList(fd.get("bestie_schools")),
      // Build 6 (9 (g)): the heads-up hour, studio time. 12 noon unless set.
      bestie_headsup_hour: bestieHeadsupHour(fd.get("bestie_headsup_hour")),
    })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return { ok: true, message: on ? "Bestie Pass is on for the dates you set." : "Saved. Bestie Pass is off." };
}

/** Decision 21(c): set the studio's flex minimum on every active flex series and
 *  every future flex class not committed and not past its cut-off. One audit row. */
export async function applyFlexMinimum(_prev: PlainState, _fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Sign in again." };
  const supabase = createClient();
  const { data: st } = await supabase.from("studio_settings").select("flex_min_bookings")
    .eq("studio_id", ctx.studioId).maybeSingle();
  const min = st?.flex_min_bookings ?? 1;
  const { data, error } = await supabase.rpc("apply_flex_minimum_to_future", {
    p_studio_id: ctx.studioId, p_min: min,
  });
  if (error) return { ok: false, message: error.message.replace(/^.*?:\s*/, "") };
  const r = data as { classes_updated: number; series_updated: number };
  revalidatePath("/settings/classes"); revalidatePath("/schedule"); revalidatePath("/series");
  return {
    ok: true,
    message: `Set ${min} on ${r.classes_updated} future flex ${r.classes_updated === 1 ? "class" : "classes"} and ${r.series_updated} recurring ${r.series_updated === 1 ? "class" : "classes"}.`,
  };
}

/**
 * Decision 131 part 2: "Renew recurring plans automatically". Charges are posted
 * to the payment route signed with the studio's Decision 128 dispatch key, so
 * turning it on also connects that key when the owner saves and none is set.
 */
export async function saveAutoRenew(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const on = String(fd.get("auto_renew_enabled") ?? "") === "on";
  const supabase = createClient();
  const { data, error } = await supabase.from("studio_settings")
    .update({ auto_renew_enabled: on })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };

  let keyNote = "";
  if (on) {
    const { data: st } = await supabase.rpc("push_status", { p_studio_id: ctx.studioId });
    if (!(st as { connected?: boolean } | null)?.connected) {
      const { deriveDispatchKey } = await import("@/lib/push");
      let key: string | null = null;
      try { key = deriveDispatchKey(process.env.INTEGRATIONS_ENCRYPTION_KEY ?? "", ctx.studioId); } catch { key = null; }
      const { error: kErr } = key
        ? await supabase.rpc("set_push_dispatch_key", { p_studio_id: ctx.studioId, p_key_hex: key })
        : { error: { code: "nokey" } };
      if (kErr) keyNote = " The studio owner needs to save this once more to connect the payment route.";
    }
  }
  revalidatePath("/settings/memberships");
  return {
    ok: true,
    message: on
      ? "Saved. Members on a recurring plan can save a card or Maya and renew automatically." + keyNote
      : "Saved. Recurring plans renew by hand again. Saved methods are kept but not charged.",
  };
}

// Decision 134 (f): the creator page's plan card. Empty = the Intro Offer.
export async function saveCreatorUpsell(_prev: PlainState, fd: FormData): Promise<PlainState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  const raw = String(fd.get("creator_upsell_plan_id") ?? "").trim();
  const supabase = createClient();
  if (raw) {
    const { data: plan } = await supabase.from("membership_plans").select("id")
      .eq("id", raw).eq("studio_id", ctx.studioId).maybeSingle();
    if (!plan) return { ok: false, message: "That plan is not one of yours." };
  }
  const { data, error } = await supabase.from("studio_settings")
    .update({ creator_upsell_plan_id: raw || null })
    .eq("studio_id", ctx.studioId).select("studio_id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "Nothing was saved. Owners and managers only." };
  revalidatePath("/settings");
  return { ok: true, message: raw ? "Saved. Creators who came to class see this plan." : "Saved. Creators who came to class see the Intro Offer." };
}
