"use client";

import { PrimaryButton, useAuthAction } from "@/components/member/ui";
import { instructorSignIn } from "./actions";
import SignInLink from "@/components/member/signin-link";

export default function LoginForm({ next = "/instructor" }: { next?: string }) {
  // Decision 140 part 10: `next` is a coach page already checked by the server
  // (coachReturn), so the password sign-in and the emailed link both land there.
  const { error, pending, onSubmit } = useAuthAction(instructorSignIn, next);
  return (
    <form onSubmit={onSubmit} className="m-card mt-5 px-4 py-4">
      <label className="m-sub block text-ink-2" htmlFor="email">Email</label>
      <input id="email" name="email" type="email" required autoComplete="email"
             className="m-tap mt-1 w-full rounded-xl border border-[color:var(--line-2)] bg-[color:var(--surface)] px-3 text-[15px] text-ink" />
      <label className="m-sub mt-4 block text-ink-2" htmlFor="password">Password</label>
      <input id="password" name="password" type="password" required autoComplete="current-password"
             className="m-tap mt-1 w-full rounded-xl border border-[color:var(--line-2)] bg-[color:var(--surface)] px-3 text-[15px] text-ink" />
      {/* Decision 134 (h): a sign-in link instead of the password. */}
      <div className="mt-3"><SignInLink next={next} role="instructor" tone="ink" /></div>
      {error && (
        <p className="mt-3 text-[13px] leading-[19px] text-ink" role="alert"
           style={{ borderLeft: "3px solid var(--coral)", paddingLeft: 8 }}>
          {error}
        </p>
      )}
      <div className="mt-4"><PrimaryButton pending={pending}>Sign in</PrimaryButton></div>
    </form>
  );
}
