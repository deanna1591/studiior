"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonClass } from "@/components/ui";
import { resendFriendInvite, type InviteState } from "../actions";

function Go({ label }: { label: string }) {
  const { pending } = useFormStatus();
  return (
    <button className={buttonClass} disabled={pending} data-testid="resend-friend-invite">
      {pending ? "Sending…" : label}
    </button>
  );
}

/**
 * Decision 90 (d): re-send a brought friend's own invite (the friend_invite
 * email, with the class and the pay step). A refusal is shown as its sentence.
 */
export function ResendFriendInvite({ memberId, label }: { memberId: string; label: string }) {
  const [state, action] = useFormState<InviteState, FormData>(resendFriendInvite, null);
  return (
    <div>
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}
      <form action={action}>
        <input type="hidden" name="member_id" value={memberId} />
        <Go label={label} />
      </form>
    </div>
  );
}
