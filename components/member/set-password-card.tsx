"use client";

import { useEffect, useState } from "react";
import { createClient } from "@/lib/supabase/client";
import { accentSolid } from "@/lib/accent-pair";
import { LATER_KEY, PASSWORD_MIN, passwordProblem, saveOutcome } from "@/lib/password-card";

/**
 * Decision 134 (h): "Set a password", at the top of the creator page, for a
 * session opened by link on a login without the password_set mark (the server
 * decides that and renders this only then). Save sets the password on the
 * signed-in session with the browser client (the public key, no server key)
 * and writes the mark in the same call, so the card is gone for good. "Later"
 * hides it for this visit (sessionStorage, so the next launch or browser
 * session shows it again). A session that is not recent enough for Supabase
 * "Secure password change" gets the line asking to open the link again.
 */
export default function SetPasswordCard() {
  const [hidden, setHidden] = useState(true);
  const [pw, setPw] = useState("");
  const [shown, setShown] = useState(false);
  const [line, setLine] = useState<string | null>(null);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    let later = false;
    try { later = sessionStorage.getItem(LATER_KEY) === "1"; } catch { /* private mode */ }
    setHidden(later);
  }, []);

  if (saved) {
    return (
      <p className="m-card m-sub mb-4 p-4 text-ink" role="status" data-testid="set-password-done">
        Password saved. Next time, sign in with your email and password.
      </p>
    );
  }
  if (hidden) return null;

  async function save() {
    const problem = passwordProblem(pw);
    if (problem) { setLine(problem); return; }
    setBusy(true);
    setLine(null);
    const supabase = createClient();
    const { error } = await supabase.auth.updateUser({ password: pw, data: { password_set: true } });
    const out = saveOutcome(error);
    // The password they typed is the one they already have: Supabase refuses
    // the whole update, mark included, so write the mark on its own.
    if (out.done && error) await supabase.auth.updateUser({ data: { password_set: true } }).catch(() => null);
    // The page reads the mark from the session token, which still carries the
    // old metadata until it is renewed: renew it now, or the next visit shows
    // the card again.
    if (out.done) await supabase.auth.refreshSession().catch(() => null);
    setBusy(false);
    if (out.done) setSaved(true);
    else setLine(out.line);
  }

  return (
    <div className="m-card mb-4 p-4" data-testid="set-password">
      <p className="text-[17px] font-bold leading-6 text-ink">Set a password</p>
      <p className="m-sub mt-1 text-ink-2">So you can sign in without waiting for a link.</p>
      <div className="mt-3 flex items-center gap-2">
        <input type={shown ? "text" : "password"} value={pw} autoComplete="new-password"
               aria-label="New password" minLength={PASSWORD_MIN}
               onChange={(e) => { setPw(e.target.value); setLine(null); }}
               className="m-tap min-w-0 flex-1 rounded-xl border border-line-2 bg-surface px-3.5 text-[16px] text-ink outline-none" />
        <button type="button" onClick={() => setShown((s) => !s)}
                className="m-tap m-micro shrink-0 px-2 font-semibold text-ink-2 underline underline-offset-4">
          {shown ? "Hide" : "Show"}
        </button>
      </div>
      <p className="m-micro mt-1.5 text-ink-3">At least {PASSWORD_MIN} characters.</p>
      {line && <p className="m-sub mt-2 text-ink" role="alert">{line}</p>}
      <div className="mt-3 flex items-center gap-3">
        <button type="button" disabled={busy} onClick={save} style={accentSolid()}
                className="m-tap m-press rounded-full px-5 py-2.5 text-[14px] font-bold disabled:opacity-60">
          {busy ? "Saving…" : "Save"}
        </button>
        <button type="button" disabled={busy}
                onClick={() => { try { sessionStorage.setItem(LATER_KEY, "1"); } catch { /* private mode */ } setHidden(true); }}
                className="m-tap m-sub px-2 text-ink-2 underline underline-offset-4">
          Later
        </button>
      </div>
    </div>
  );
}
