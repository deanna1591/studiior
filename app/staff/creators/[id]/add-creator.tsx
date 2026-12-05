"use client";

import { useEffect, useState } from "react";
import { useFormState } from "react-dom";
import { usePathname, useRouter } from "next/navigation";
import { buttonClass, buttonQuietClass, inputClass } from "@/components/ui";
import { addCreator, type AddCreatorState } from "../actions";

const FIELDS: { key: string; label: string; required?: boolean; type?: string; area?: boolean; hint?: string }[] = [
  { key: "name", label: "Name", required: true },
  { key: "instagram_handle", label: "Instagram", required: true, hint: "@name or a profile link" },
  { key: "email", label: "Email", required: true, type: "email" },
  { key: "follower_count", label: "Followers", hint: "A whole number" },
  { key: "sample_link", label: "Sample link" },
  { key: "collab_style", label: "Collab type" },
  { key: "notes", label: "Pitch", area: true },
];

/**
 * Decision 134 (e): "Add a creator". A sheet with the importer's fields; a
 * refusal shows beside its field, and a saved creator is highlighted in the
 * list (?added=id) and can be invited at once.
 */
export default function AddCreator({ campaignId }: { campaignId: string }) {
  const [open, setOpen] = useState(false);
  const [state, action] = useFormState<AddCreatorState, FormData>(addCreator, null);
  const router = useRouter();
  const path = usePathname();

  useEffect(() => {
    if (state?.ok && state.id) {
      setOpen(false);
      router.replace(`${path}?added=${state.id}#applicants`, { scroll: false });
    }
  }, [state, router, path]);

  const err = (k: string) => (state && !state.ok ? state.errors?.[k] : undefined);
  const general = state && !state.ok && !state.errors ? state.message : null;

  return (
    <>
      <button type="button" onClick={() => setOpen(true)} className={buttonClass} data-testid="add-creator">
        Add a creator
      </button>
      {state?.ok && <p className="mt-2 text-[12.5px] text-ink-2" role="status">{state.message}</p>}
      {open && (
        <div className="fixed inset-0 z-50 flex items-end justify-center sm:items-center" role="dialog" aria-modal="true"
             aria-label="Add a creator">
          <button aria-label="Close" onClick={() => setOpen(false)} className="absolute inset-0 bg-black/40" />
          <div className="relative flex max-h-[85vh] w-full max-w-lg flex-col overflow-hidden rounded-t-2xl bg-surface shadow-xl sm:rounded-2xl">
            <div className="flex items-center justify-between border-b border-line px-4 py-3">
              <p className="text-[15px] font-semibold text-ink">Add a creator</p>
              <button type="button" onClick={() => setOpen(false)} className="text-[13px] text-ink-2">Close</button>
            </div>
            <form action={action} className="flex-1 space-y-3 overflow-y-auto px-4 py-4" noValidate>
              <input type="hidden" name="campaign_id" value={campaignId} />
              {FIELDS.map((f) => (
                <label key={f.key} className="block text-[13px]">
                  <span className="text-ink">{f.label}{f.required ? "" : " (optional)"}</span>
                  {f.area ? (
                    <textarea name={f.key} rows={3} className={`${inputClass} mt-1 w-full`} />
                  ) : (
                    <input name={f.key} type={f.type ?? "text"} className={`${inputClass} mt-1 w-full`}
                           aria-invalid={!!err(f.key)} />
                  )}
                  {err(f.key) ? <span className="mt-1 block text-[12px] text-coral">{err(f.key)}</span>
                    : f.hint ? <span className="mt-1 block text-[12px] text-ink-3">{f.hint}</span> : null}
                </label>
              ))}
              {general && <p className="text-[12.5px] text-coral" role="alert">{general}</p>}
              <div className="flex items-center gap-2 pt-1">
                <button type="submit" className={buttonClass}>Add</button>
                <button type="button" onClick={() => setOpen(false)} className={buttonQuietClass}>Cancel</button>
              </div>
              <p className="text-[12px] text-ink-3">
                They are added like an imported applicant, not invited yet. Tick them in the list to invite.
              </p>
            </form>
          </div>
        </div>
      )}
    </>
  );
}
