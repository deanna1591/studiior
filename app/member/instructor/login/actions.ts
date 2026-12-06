"use server";

import { createClient } from "@/lib/supabase/server";
import { markPasswordSet } from "@/lib/password-mark";

export type SignInState = { error: string } | { ok: true } | null;

/**
 * Sign in and land on THEIR OWN SCREEN.
 *
 * An instructor signing in through the staff app used to arrive at the
 * dashboard — a wall of revenue, churn and occupancy about a business that is
 * not theirs, most of which the database then refuses to answer. This checks
 * they are an instructor here and sends them to the portal.
 */
export async function instructorSignIn(
  _prev: SignInState, form: FormData,
): Promise<SignInState> {
  const supabase = createClient();
  const { data: signed, error } = await supabase.auth.signInWithPassword({
    email: String(form.get("email") ?? "").trim(),
    password: String(form.get("password") ?? ""),
  });
  if (error) return { error: "That email and password do not match." };
  // Decision 134 (h): this login has a password; never blocks the sign-in.
  await markPasswordSet(supabase, signed.user?.user_metadata);

  const { data } = await supabase.rpc("my_instructor");
  if (!data) {
    await supabase.auth.signOut();
    return {
      error: "That account is not an instructor at this studio. " +
             "If you are staff, sign in on the main site instead.",
    };
  }
  // NOT a server redirect. A server-action redirect() to a member path renders
  // its target against the STAFF app — the Host->app rewrite middleware applies
  // to a normal request is not applied to the inline render of a redirect
  // target, so `resolveHost` falls back to its staff default and /instructor
  // 404s. Proved by redirecting here to "/" and getting the staff dashboard on
  // reform.localhost. The form does a full-document navigation instead, which
  // re-enters middleware with the right Host. See lib/tenant memberRedirectUrl
  // note.
  return { ok: true };
}
