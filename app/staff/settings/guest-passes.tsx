"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { saveGuestPasses, type PlainState } from "./actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

/**
 * The Bring a friend switch (Decision 26's door, Decision 90 (b)'s rule). Off, the
 * member app shows no Bring a friend card. Turning it off never removes a friend
 * already booked. The wording is friendSettingsCopy (Decision 90 (c), Step 59a).
 */
export default function GuestPassesPanel({ enabled, copy }: { enabled: boolean; copy: { label: string; sentence: string; help: string } }) {
  const [state, action] = useFormState<PlainState, FormData>(saveGuestPasses, null);

  return (
    <form action={action} className="max-w-2xl">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}

      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <label className="flex items-start gap-2.5">
          <input type="checkbox" name="guest_passes_enabled" defaultChecked={enabled} className="mt-1" />
          <span className="text-[13px] leading-[19px] text-ink">
            <span className="font-medium">{copy.label}</span> {copy.sentence}
            <span className="block text-[12px] leading-[18px] text-ink-3">{copy.help}</span>
          </span>
        </label>

        <div className="mt-3"><Save /></div>
      </div>
    </form>
  );
}
