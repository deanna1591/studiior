"use server";

import { revalidatePath } from "next/cache";
import { getStaffContext } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { fullName } from "@/lib/full-name";

// Decision 121: transfer, add and remove member credit. Owner and manager only;
// the functions enforce it (PT403), these only turn the answer into a sentence.

export type CreditState = { ok: boolean; message: string } | null;
export type CreditHit = { id: string; name: string; email: string | null; phone: string | null };

function cents(raw: FormDataEntryValue | null): number {
  const n = Math.round(Number(String(raw ?? "").trim().replace(/,/g, "")) * 100);
  return Number.isFinite(n) ? n : 0;
}

function say(err: { code?: string; message: string }): string {
  if (err.code === "PT403" && /owners and managers/.test(err.message)) return "Only owners and managers can do that.";
  return err.message;
}

/** Another member at this studio, by name, email or phone. */
export async function searchCreditMembers(term: string, exclude: string): Promise<CreditHit[]> {
  const t = term.trim().replace(/[%,()]/g, "");
  if (t.length < 2) return [];
  const ctx = await getStaffContext();
  if (!ctx) return [];
  const supabase = createClient();
  const digits = t.replace(/\D/g, "");
  const ors = [`first_name.ilike.%${t}%`, `last_name.ilike.%${t}%`, `email.ilike.%${t}%`];
  if (digits.length >= 4) ors.push(`phone.ilike.%${digits.slice(-9)}%`);
  const { data } = await supabase.from("members")
    .select("id, first_name, last_name, email, phone")
    .eq("studio_id", ctx.studioId).is("deleted_at", null).neq("id", exclude)
    .or(ors.join(",")).order("first_name").limit(8);
  return (data ?? []).map((m) => ({ id: m.id, name: fullName(m.first_name, m.last_name), email: m.email, phone: m.phone }));
}

export async function transferCredit(_p: CreditState, fd: FormData): Promise<CreditState> {
  const from = String(fd.get("member_id") ?? "");
  const to = String(fd.get("to_member_id") ?? "");
  const amount = cents(fd.get("amount"));
  if (!to) return { ok: false, message: "Choose who receives the credit." };
  if (amount <= 0) return { ok: false, message: "An amount is needed." };
  const supabase = createClient();
  const { error } = await supabase.rpc("credit_transfer", {
    p_from: from, p_to: to, p_amount: amount, p_reason: String(fd.get("reason") ?? ""),
  });
  if (error) return { ok: false, message: say(error) };
  revalidatePath(`/members/${from}`);
  revalidatePath(`/members/${to}`);
  return { ok: true, message: "Credit sent." };
}

export async function addCredit(_p: CreditState, fd: FormData): Promise<CreditState> {
  const member = String(fd.get("member_id") ?? "");
  const amount = cents(fd.get("amount"));
  if (amount <= 0) return { ok: false, message: "An amount is needed." };
  const supabase = createClient();
  const { error } = await supabase.rpc("credit_add", {
    p_member_id: member, p_amount: amount, p_reason: String(fd.get("reason") ?? ""),
    p_note: String(fd.get("note") ?? "").trim() || undefined,
  });
  if (error) return { ok: false, message: say(error) };
  revalidatePath(`/members/${member}`);
  return { ok: true, message: "Credit added." };
}

export async function removeCredit(_p: CreditState, fd: FormData): Promise<CreditState> {
  const member = String(fd.get("member_id") ?? "");
  const amount = cents(fd.get("amount"));
  if (amount <= 0) return { ok: false, message: "An amount is needed." };
  const supabase = createClient();
  const { error } = await supabase.rpc("credit_remove", {
    p_member_id: member, p_amount: amount, p_reason: String(fd.get("reason") ?? ""),
  });
  if (error) return { ok: false, message: say(error) };
  revalidatePath(`/members/${member}`);
  return { ok: true, message: "Credit removed." };
}
