"use client";

import { useEffect, useRef } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass, inputClass } from "@/components/ui";
import { saveImage, type CodeState } from "../actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving" : "Save image link"}</button>;
}

/** Decision 149 (a): the picture of a shared code's offer, reused in email drafts. */
export default function ImageLink({ batchId, url }: { batchId: string; url: string | null }) {
  const [state, action] = useFormState<CodeState, FormData>(saveImage.bind(null, batchId), null);
  // "Add image" on the list lands here, ready to paste.
  const field = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (window.location.hash !== "#image_url") return;
    field.current?.scrollIntoView({ block: "center" });
    field.current?.focus({ preventScroll: true });
  }, []);
  return (
    <form action={action} className="mb-5 max-w-2xl rounded border border-line bg-surface px-3.5 py-3" data-testid="image-link">
      <label className="block text-[13px] font-semibold text-ink" htmlFor="image_url">Image link (optional)</label>
      <p className="mt-0.5 text-[12px] leading-[17px] text-ink-2">A picture of the offer. Email drafts from this week&rsquo;s actions use it, and a tap on it opens the booking page. It must start with https://.</p>
      <div className="mt-2 flex flex-wrap items-center gap-2">
        <input ref={field} id="image_url" name="image_url" type="url" inputMode="url" maxLength={1000} placeholder="https://" defaultValue={url ?? ""} className={`${inputClass} min-w-0 flex-1`} />
        <Save />
      </div>
      {state && <div className="mt-2"><Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice></div>}
      {/* eslint-disable-next-line @next/next/no-img-element */}
      {url && <img src={url} alt="The offer's picture" className="mt-3 max-h-48 max-w-full rounded border border-line" />}
    </form>
  );
}
