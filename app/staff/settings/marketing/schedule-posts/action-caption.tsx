"use client";

import { useState } from "react";
import { FALLBACK_NOTE, type Fallback } from "@/lib/action-drafts";
import { buttonQuietClass, inputClass } from "@/components/ui";

/** Decision 149 (3): the caption for this week's post, to check, change and copy. The app does not post. */
export default function ActionCaption({ caption, ai, fallback }: { caption: string; ai: boolean; fallback?: Fallback | null }) {
  const [text, setText] = useState(caption);
  const [copied, setCopied] = useState<boolean | null>(null);
  return (
    <section className="mt-4 max-w-2xl rounded border border-line bg-surface p-3.5" data-testid="action-caption">
      <label className="block text-[13px] font-semibold text-ink" htmlFor="action-caption">Caption for this week&rsquo;s post</label>
      <p className="mt-0.5 text-[12px] leading-[17px] text-ink-2">{ai ? "Drafted by AI. Check it, change it, then copy it." : FALLBACK_NOTE[fallback ?? "ai_off"]} The app does not post for you.</p>
      <textarea id="action-caption" rows={5} value={text} onChange={(e) => { setText(e.target.value); setCopied(null); }} className={`${inputClass} mt-2 w-full`} />
      <button type="button" className={`${buttonQuietClass} mt-2`}
        onClick={async () => { try { await navigator.clipboard.writeText(text); setCopied(true); } catch { setCopied(false); } }}>{copied ? "Copied" : "Copy this caption"}</button>
      {copied === false && <span className="ml-2 text-[12px] text-ink-2" role="status">Select the text and copy it yourself.</span>}
    </section>
  );
}
