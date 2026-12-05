"use client";

import { useTransition } from "react";
import { signOut } from "@/app/member/actions";
import { forgetBook } from "@/lib/book-store";

/** Decision 134: signed in as somebody else; sign out and come back to this link. */
export default function SignOutAndRetry({ token }: { token: string }) {
  const [pending, start] = useTransition();
  return (
    <button type="button" disabled={pending}
      onClick={() => start(async () => { forgetBook(); await signOut(); window.location.href = `/creator/${token}`; })}
      className="m-sub mt-4 inline-block text-ink underline underline-offset-4">
      Sign out and use the invited email
    </button>
  );
}
