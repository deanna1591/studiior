"use client";

import { useState, useTransition } from "react";
import { sendSignInLink } from "@/app/member/actions";
import { LINK_SENT } from "@/lib/password-card";

/**
 * Decision 134 (h): "Email me a sign-in link", under the password field on
 * /login and /instructor/login. It uses the email already typed in the sign-in
 * form, so it is one tap. The answer is always the same sentence, whether or
 * not the address has an account; an empty or malformed address asks for it.
 */
export default function SignInLink({ next, role, tone, variant = "text" }: {
  next: string; role: "member" | "instructor"; tone: "glass" | "ink";
  /** Decision 152, build 6d: "button" draws a full second button (the member login). */
  variant?: "text" | "button";
}) {
  const [said, setSaid] = useState<{ ok: boolean; line: string } | null>(null);
  const [pending, start] = useTransition();
  const color = tone === "glass" ? "rgb(255 255 255 / 0.85)" : "var(--ink-2)";
  return (
    <div data-testid="signin-link">
      <button type="button" disabled={pending}
              className={variant === "button"
                ? `m-action flex w-full items-center justify-center rounded-xl border text-[16px] font-semibold disabled:opacity-60 ${
                    tone === "glass" ? "border-white/45 text-white" : "border-line-2 bg-surface text-ink"}`
                : "m-micro m-tap block w-full text-center font-semibold underline underline-offset-4 disabled:opacity-60"}
              style={variant === "button" ? undefined : { color }}
              onClick={(e) => {
                const form = e.currentTarget.closest("form");
                const email = (form?.querySelector('input[name="email"]') as HTMLInputElement | null)?.value ?? "";
                const fd = new FormData();
                fd.set("email", email);
                fd.set("next", next);
                fd.set("role", role);
                setSaid(null);
                start(async () => {
                  const res = await sendSignInLink(null, fd);
                  setSaid(res && "error" in res ? { ok: false, line: res.error } : { ok: true, line: LINK_SENT });
                });
              }}>
        {pending ? "Sending…" : "Email me a sign-in link"}
      </button>
      {said && (
        <p role="status" className="m-micro mt-1.5 text-center" style={{ color }}>
          {said.line}
        </p>
      )}
    </div>
  );
}
