"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";
import { FIELDS, toCents, type PlanType } from "@/lib/plans";
import { clampBadge } from "@/lib/plan-order";
import { localInputToIso } from "@/lib/plan-sale";
import type { Database } from "@/lib/database.types";

/** The generated row type, minus the tenant key the action supplies itself. */
type PlanFields = Omit<Database["public"]["Tables"]["membership_plans"]["Insert"], "studio_id">;

export type PlanFormState = { error: string } | null;

/**
 * Build the row from the form, dropping everything the plan type does not use.
 *
 * The form hides those fields; this is what makes them actually absent. A
 * client can post whatever it likes, so billing_interval on a class pack is
 * discarded here rather than trusted because the UI would not have offered it.
 */
type ReadResult =
  | { ok: false; error: string }
  | { ok: true; row: PlanFields };

async function studioSwitches(studioId: string): Promise<{ seatCaps: boolean; peakHours: boolean; conversionOn: boolean }> {
  const supabase = createClient();
  const { data } = await supabase.from("studio_settings")
    .select("seat_caps_enabled, peak_allowance_enabled, conversion_bonus_enabled").eq("studio_id", studioId).maybeSingle();
  return {
    seatCaps: data?.seat_caps_enabled ?? false,
    peakHours: data?.peak_allowance_enabled ?? false,
    conversionOn: data?.conversion_bonus_enabled ?? false,
  };
}

function readForm(fd: FormData, currency: string, seatCaps: boolean, peakHours: boolean, conversionOn: boolean, timeZone: string): ReadResult {
  const type = String(fd.get("type") ?? "") as PlanType;
  const f = FIELDS[type];
  if (!f) return { ok: false, error: "Pick a plan type." };

  const name = String(fd.get("name") ?? "").trim();
  if (!name) return { ok: false, error: "A plan needs a name." };

  const price = toCents(String(fd.get("price") ?? ""));
  if (price === null) return { ok: false, error: "Price must be an amount like 2800 or 2800.00." };

  // Decision 76: a group plan needs a size of 2 or more (the CHECK enforces it;
  // this gives a sentence rather than a constraint name).
  if (type === "group") {
    const gs = Number(String(fd.get("group_size") ?? "").trim());
    if (!Number.isFinite(gs) || gs < 2) {
      return { ok: false, error: "A group plan needs a group size of 2 or more." };
    }
  }

  const signup = toCents(String(fd.get("signup_fee") ?? "0")) ?? 0;

  const num = (key: string): number | null => {
    const raw = String(fd.get(key) ?? "").trim();
    if (raw === "") return null;
    const n = Number(raw);
    return Number.isFinite(n) && n >= 0 ? Math.floor(n) : null;
  };

  const classTypeIds = fd.getAll("class_type_ids").map(String).filter(Boolean);

  return {
    ok: true,
    row: {
      name,
      description: String(fd.get("description") ?? "").trim() || null,
      type,
      price_cents: price,
      currency,
      visibility: String(fd.get("visibility") ?? "public"),
      status: String(fd.get("status") ?? "active"),
      signup_fee_cents: signup,

      billing_interval: f.billing
        ? (String(fd.get("billing_interval") ?? "month") as "week" | "month" | "quarter" | "year")
        : null,
      billing_interval_count: f.billing ? (num("billing_interval_count") ?? 1) : 1,

      // Decision 12 amendment: a drop-in is exactly one class (locked); a trial
      // defaults to one so it can never activate as unlimited. A readonly input
      // is not a constraint, so it is enforced here too.
      credits: f.credits
        ? (type === "drop_in" ? 1 : type === "trial" ? (num("credits") ?? 1) : num("credits"))
        : null,
      credits_per_period: f.creditsPerPeriod ? num("credits_per_period") : null,
      validity_days: f.validity ? num("validity_days") : null,

      commitment_months: f.commitment ? (num("commitment_months") ?? 0) : 0,
      cancellation_notice_days: f.commitment ? (num("cancellation_notice_days") ?? 0) : 0,
      freeze_allowed: f.freeze ? fd.get("freeze_allowed") === "on" : false,
      max_freeze_days: f.freeze ? num("max_freeze_days") : null,
      // Decision 124: the rescue offer, recurring plans only.
      ...(type === "recurring" && fd.get("rescue_offer")
        ? { rescue_offer: fd.get("rescue_offer") === "freeze" ? "freeze" : "free_class" } : {}),

      // Decision 22/31: written only while the studio runs the bonus, so an
      // edit with the switch off leaves the plan's stored value untouched.
      ...(conversionOn ? { counts_for_conversion: fd.get("counts_for_conversion") === "on" } : {}),

      booking_window_days: num("booking_window_days"),
      max_bookings_per_day: num("max_bookings_per_day"),

      // Decision 24. Spread rather than assigned, so that a studio with the
      // switch OFF leaves these three columns entirely alone: an update that
      // wrote nulls would silently wipe a limit the studio had chosen, and the
      // whole point of the switch is that turning it off keeps the numbers.
      // Decision 24. Spread for the same reason as the seat columns below: a
      // studio with the switch off leaves them untouched rather than nulled.
      // Only sent for a plan the CHECK would actually accept one on, so a
      // posted field on a class pack is discarded here rather than arriving as
      // a constraint name in an error message.
      ...(peakHours && type === "recurring" && num("credits_per_period") === null
        ? {
            peak_allowance: num("peak_allowance"),
            peak_allowance_period:
              String(fd.get("peak_allowance_period") ?? "week") === "month" ? "month" : "week",
          }
        : {}),

      // Decision 24 (a): the most ever sold; blank = no cap.
      max_sold: num("max_sold"),

      // Decision 132: the sale window, entered in the studio's time zone; blank = no limit.
      sale_starts_at: localInputToIso(String(fd.get("sale_starts_at") ?? ""), timeZone),
      sale_ends_at: localInputToIso(String(fd.get("sale_ends_at") ?? ""), timeZone),

      ...(seatCaps
        ? {
            max_active_members: num("max_active_members"),
            // A "places left" threshold is meaningless without a limit, and
            // the CHECK refuses the pair — so it is dropped here rather than
            // sent to be rejected with a constraint name in the message.
            show_remaining_below: num("max_active_members") === null
              ? null : num("show_remaining_below"),
            on_limit_reached:
              String(fd.get("on_limit_reached") ?? "hide") === "staff_only"
                ? "staff_only" : "hide",
          }
        : {}),

      // Decision 76: group plan size + booking window. For any other type the
      // columns stay null/default (the CHECK requires group_size iff group).
      ...(type === "group"
        ? { group_size: num("group_size"), group_book_within_days: num("group_book_within_days") ?? 30 }
        : {}),

      // {class_type_ids: []} is "covers everything" to book_class(), so an
      // empty selection stores an empty object rather than an empty array.
      // Decision 116: a private pack carries a sentinel restriction no class type
      // matches, so every coverage reader treats it as covering no group class.
      // Decision 116(d): a private pack names the session type it is for.
      private_pack: type === "class_pack" && !!String(fd.get("private_session_type_id") ?? ""),
      private_session_type_id: type === "class_pack" && String(fd.get("private_session_type_id") ?? "")
        ? String(fd.get("private_session_type_id")) : null,
      restrictions: type === "class_pack" && !!String(fd.get("private_session_type_id") ?? "")
        ? { class_type_ids: ["private-only"] }
        : classTypeIds.length > 0 ? { class_type_ids: classTypeIds } : {},

      // No Stripe wiring in this step.
      stripe_product_id: null,
      stripe_price_id: null,
    },
  };
}

/**
 * Turn a database refusal into something an owner can act on.
 *
 * These constraints exist because the form is not the only writer (migration
 * 009). When one fires here it usually means a genuine collision — two plans
 * with one name — rather than a mis-shaped row, since readForm() already
 * strips fields the type does not use.
 */
function explain(error: { code?: string; message: string }): string {
  if (error.code === "23505" && /membership_plans_active_name/.test(error.message)) {
    return "There is already an active plan with that name. Rename this one, or archive the existing plan first — archived plans keep their names.";
  }
  if (error.code === "23514" && /plan_peak_allowance_unlimited_only/.test(error.message)) {
    return "A peak limit only applies to a plan with unlimited classes. A plan that includes a set number of classes already has that number as its limit.";
  }
  if (error.code === "23514" && /plan_seat_cap_positive/.test(error.message)) {
    return "A limit of nought is not a limit — it is an archived plan. Leave it empty for no limit.";
  }
  if (error.code === "23514" && /membership_plans_sale_window_check/.test(error.message)) {
    return "\"On sale until\" must be after \"On sale from\".";
  }
  if (error.code === "23514") {
    return `That combination of fields is not valid for this plan type (${error.message}).`;
  }
  if (/row-level security/i.test(error.message) || error.code === "42501") {
    return "Your role cannot change plans. Owners and managers only.";
  }
  // Decision 57 follow-up: a belt for the plan-delete FK. guard_plan_delete
  // raises PT409 with the sentence before the FK is ever reached, so this fires
  // only if that guard is somehow absent — never the raw constraint name.
  if (error.code === "23503" && /memberships_plan_id_fkey/.test(error.message)) {
    return "This plan has memberships on it, so it can't be deleted. Archive it instead — archived plans can't be bought and keep their history.";
  }
  return error.message;
}

export async function createPlan(_prev: PlanFormState, fd: FormData): Promise<PlanFormState> {
  const ctx = await getStaffContext();
  if (!ctx) return { error: "Not signed in." };

  const sw = await studioSwitches(ctx.studioId);
  const parsed = readForm(fd, ctx.currency, sw.seatCaps, sw.peakHours, sw.conversionOn, ctx.timeZone);
  if (!parsed.ok) return { error: parsed.error };

  const supabase = createClient();
  // No role check here. plans_manager_write decides; front desk and instructors
  // are refused by the policy, which is the permission that actually exists.
  const { data, error } = await supabase
    .from("membership_plans")
    .insert({ ...parsed.row, studio_id: ctx.studioId })
    .select("id")
    .single();

  if (error) return { error: explain(error) };

  revalidatePath("/plans");
  redirect(`/plans/${data.id}?saved=1`);
}

export async function updatePlan(_prev: PlanFormState, fd: FormData): Promise<PlanFormState> {
  const ctx = await getStaffContext();
  if (!ctx) return { error: "Not signed in." };

  const id = String(fd.get("id") ?? "");
  const sw = await studioSwitches(ctx.studioId);
  const parsed = readForm(fd, ctx.currency, sw.seatCaps, sw.peakHours, sw.conversionOn, ctx.timeZone);
  if (!parsed.ok) return { error: parsed.error };

  const supabase = createClient();
  const { data, error } = await supabase
    .from("membership_plans")
    .update(parsed.row)
    .eq("id", id)
    .select("id");

  if (error) return { error: explain(error) };

  // RLS blocks an UPDATE by making the row invisible, not by raising. Without
  // this check a refused edit returns no error and zero rows, and the screen
  // would cheerfully report "saved" having changed nothing.
  if (!data || data.length === 0) {
    return { error: "Your role cannot edit plans. Owners and managers only." };
  }

  revalidatePath("/plans");
  revalidatePath(`/plans/${id}`);
  redirect(`/plans/${id}?saved=1`);
}

export async function setPlanStatus(_prev: PlanFormState, fd: FormData): Promise<PlanFormState> {
  const ctx = await getStaffContext();
  if (!ctx) return { error: "Not signed in." };

  const id = String(fd.get("id") ?? "");
  const status = String(fd.get("status") ?? "");
  if (status !== "active" && status !== "archived") return { error: "Unknown status." };

  const supabase = createClient();
  const { data, error } = await supabase
    .from("membership_plans")
    .update({ status })
    .eq("id", id)
    .select("id");

  if (error) return { error: explain(error) };
  if (!data || data.length === 0) {
    return { error: "Your role cannot archive plans. Owners and managers only." };
  }

  revalidatePath("/plans");
  revalidatePath(`/plans/${id}`);
  return null;
}

/**
 * Decision 74: set the display order of a studio's LIVE plans in one atomic
 * write. The staff list passes every live plan id in the new order; reorder_plans
 * sets sort_order 1..n (owner/manager guard inside, cross-studio refusal). The
 * RPC is the boundary, so no role check here.
 */
export async function reorderPlans(planIds: string[]): Promise<{ error: string } | null> {
  const ctx = await getStaffContext();
  if (!ctx) return { error: "Not signed in." };
  const supabase = createClient();
  const { error } = await supabase.rpc("reorder_plans", {
    p_studio_id: ctx.studioId,
    p_plan_ids: planIds,
  });
  if (error) {
    if (error.code === "PT403") return { error: "Your role cannot change plan order. Owners and managers only." };
    if (error.code === "PT400") return { error: "That list of plans is out of date — reload the page and try again." };
    return { error: error.message };
  }
  revalidatePath("/plans");
  revalidatePath("/account/plan");
  return null;
}

/**
 * Decision 74: a plan's Featured flag and badge, written through the existing
 * plans_manager_write RLS (owner/manager). badge is trimmed and clamped to the
 * 24-char ceiling so a write can never be refused by the CHECK.
 */
export async function setPlanFeature(
  planId: string, featured: boolean, badge: string | null,
): Promise<{ error: string } | null> {
  const ctx = await getStaffContext();
  if (!ctx) return { error: "Not signed in." };
  const supabase = createClient();
  const { data, error } = await supabase
    .from("membership_plans")
    .update({ featured, badge: clampBadge(badge) })
    .eq("id", planId)
    .select("id");
  if (error) return { error: explain(error) };
  // RLS refuses by making the row invisible, not by raising.
  if (!data || data.length === 0) {
    return { error: "Your role cannot change plans. Owners and managers only." };
  }
  revalidatePath("/plans");
  revalidatePath("/account/plan");
  return null;
}

export async function deletePlan(_prev: PlanFormState, fd: FormData): Promise<PlanFormState> {
  const ctx = await getStaffContext();
  if (!ctx) return { error: "Not signed in." };

  const id = String(fd.get("id") ?? "");
  const supabase = createClient();
  const { data, error } = await supabase
    .from("membership_plans")
    .delete()
    .eq("id", id)
    .select("id");

  if (error) {
    // PT409 from guard_plan_delete(): the plan has members on it. The database
    // is the thing that knows, and it refuses on every path, not just this one.
    if (error.code === "PT409") return { error: error.message };
    return { error: explain(error) };
  }
  if (!data || data.length === 0) {
    return { error: "Your role cannot delete plans. Owners and managers only." };
  }

  revalidatePath("/plans");
  redirect("/plans");
}
