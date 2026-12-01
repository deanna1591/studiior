"use client";

import { useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { saveWebsiteChat, type PlainState } from "./actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

/**
 * Decision 125 (5): the website chat widget switch, under "Members can message
 * the studio", and the embed block with this studio's slug and the publishable
 * key filled in. The widget refuses when either switch is off.
 */
export default function WebsiteChatPanel({
  enabled, messagesEnabled, embedCode,
}: { enabled: boolean; messagesEnabled: boolean; embedCode: string }) {
  const [state, action] = useFormState<PlainState, FormData>(saveWebsiteChat, null);
  const [show, setShow] = useState(false);
  const [copied, setCopied] = useState(false);

  async function copy() {
    try {
      await navigator.clipboard.writeText(embedCode);
      setCopied(true);
      setTimeout(() => setCopied(false), 2500);
    } catch {
      const ta = document.getElementById("website-chat-code") as HTMLTextAreaElement | null;
      ta?.select();
    }
  }

  return (
    <div className="mt-3 max-w-2xl">
      <form action={action}>
        {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}
        <div className="rounded border border-line bg-surface px-3.5 py-3">
          <label className="flex items-start gap-2.5">
            <input type="checkbox" name="website_chat_enabled" defaultChecked={enabled} className="mt-1" />
            <span className="text-[13px] leading-[19px] text-ink">
              <span className="font-medium">Website chat widget</span>
              <span className="block text-[12px] leading-[18px] text-ink-2">
                A chat button on every page of your website. Visitors send you a message, it
                lands in Messages, and your reply reaches them by email. Off by default.
                {!messagesEnabled && <> It only works while &ldquo;Members can message the studio&rdquo; is on.</>}
              </span>
            </span>
          </label>
          <div className="mt-3 flex flex-wrap items-center gap-2">
            <Save />
            <button type="button" className={buttonQuietClass} onClick={() => setShow((s) => !s)}>
              {show ? "Hide embed code" : "Copy embed code"}
            </button>
          </div>
          {show && (
            <div className="mt-3">
              <p className="text-[12px] leading-[18px] text-ink-2">
                In Webflow: Site settings → Custom code → Footer code. Paste this block there and
                publish, so the button shows on every page.
              </p>
              <textarea id="website-chat-code" readOnly value={embedCode} rows={8}
                        className="mt-2 w-full rounded border border-line bg-paper p-2 font-mono text-[11px] leading-[16px] text-ink" />
              <button type="button" className={buttonQuietClass} onClick={copy}>
                {copied ? "Copied" : "Copy"}
              </button>
            </div>
          )}
        </div>
      </form>
    </div>
  );
}
