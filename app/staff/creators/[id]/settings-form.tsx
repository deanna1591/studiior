"use client";

import { useEffect, useState } from "react";
import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonClass, inputClass } from "@/components/ui";
import { saveSettings } from "../actions";

export type Campaign = {
  id: string; name: string; status: string; free_classes: number; monthly_cap: number; selection_day: number;
  creator_min_bookings: number; created_at?: string | null;
  posting_days: number; insights_days: number; winners_per_round: number; prize_classes: number;
  prize_validity_days: number; deliverables: string[]; judge_user_ids: string[];
  rubric: { key: string; label: string; weight: number }[]; rights_text: string | null;
  not_selected_promo_id: string | null; tryout_plan_id: string | null;
};

const NUMS: [keyof Campaign, string, string][] = [
  ["free_classes", "Free classes per creator", "Once for the whole programme"],
  ["monthly_cap", "Monthly seat cap", "Creator-session bookings per month; edit a single month above"],
  // Decision 134 (a)
  ["creator_min_bookings", "Creator session minimum", "A creator session runs when this many creators have booked by the flex cut-off."],
  ["selection_day", "Selection day", "Day of the following month winners are picked (1 to 28)"],
  ["posting_days", "Posting deadline (days)", "After attending"],
  ["insights_days", "Insights deadline (days)", "After posting"],
  ["winners_per_round", "Winners per round", ""],
  ["prize_classes", "Prize pack: classes", ""],
  ["prize_validity_days", "Prize pack: valid for (days)", ""],
];

function Save() {
  const { pending } = useFormStatus();
  return <button type="submit" className={buttonClass} disabled={pending}>{pending ? "Saving…" : "Save settings"}</button>;
}

/** Decision 134: the campaign's settings. The database validates every value. */
export default function SettingsForm({ campaign: c, staff, promos }: {
  campaign: Campaign;
  staff: { user_id: string; email: string; role: string }[];
  promos: { id: string; code: string; status: string }[];
}) {
  const [res, action] = useFormState(saveSettings, null);
  const [rubric, setRubric] = useState(c.rubric);
  const total = rubric.reduce((s, r) => s + (Number(r.weight) || 0), 0);
  // Every save is confirmed, a repeat save included: the page toast (ToastHost
  // on the campaign page) fires on each success; the inline Notice by the
  // button carries the result, an error in coral and kept until the next save.
  useEffect(() => {
    if (res?.ok) window.dispatchEvent(new CustomEvent("studiior:toast", { detail: res.message }));
  }, [res]);
  return (
    <form action={action} className="space-y-4 rounded border border-line bg-surface px-4 py-4">
      <input type="hidden" name="campaign_id" value={c.id} />
      <label className="block text-[13px] font-medium">Name
        <input name="name" defaultValue={c.name} maxLength={80} className={inputClass} />
      </label>
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        {NUMS.map(([k, label, hint]) => (
          <label key={k} className="block text-[13px] font-medium">{label}
            <input name={k} type="number" min={1} defaultValue={String(c[k] ?? "")} className={inputClass} />
            {hint && <span className="block text-[11px] font-normal text-ink-3">{hint}</span>}
          </label>
        ))}
      </div>
      <fieldset>
        <legend className="text-[13px] font-medium">Required deliverables</legend>
        {[["reel", "Reel"], ["feed_post", "Feed post"], ["story", "Story"]].map(([v, l]) => (
          <label key={v} className="mr-4 inline-flex items-center gap-1.5 text-[13px]">
            <input type="checkbox" name="deliverables" value={v} defaultChecked={c.deliverables.includes(v)} /> {l}
          </label>
        ))}
      </fieldset>
      <fieldset>
        <legend className="text-[13px] font-medium">Judges</legend>
        {staff.map((s) => (
          <label key={s.user_id} className="mr-4 inline-flex items-center gap-1.5 text-[13px]">
            <input type="checkbox" name="judge_user_ids" value={s.user_id} defaultChecked={c.judge_user_ids.includes(s.user_id)} />
            {s.email} <span className="text-ink-3">({s.role.replace("_", " ")})</span>
          </label>
        ))}
      </fieldset>
      <fieldset>
        <legend className="text-[13px] font-medium">Rubric <span className={total === 100 ? "text-ink-3" : "text-coral"}>({total} of 100)</span></legend>
        {rubric.map((r, i) => (
          <div key={i} className="mt-1 flex gap-2">
            <input name="rubric_label" value={r.label} className={inputClass}
              onChange={(e) => setRubric((x) => x.map((y, j) => (j === i ? { ...y, label: e.target.value } : y)))} />
            <input name="rubric_weight" type="number" min={1} value={r.weight} className={`${inputClass} w-24`}
              onChange={(e) => setRubric((x) => x.map((y, j) => (j === i ? { ...y, weight: Number(e.target.value) } : y)))} />
          </div>
        ))}
        <button type="button" className="mt-1 text-[12.5px] underline" onClick={() => setRubric((x) => [...x, { key: "", label: "", weight: 0 }])}>
          Add a line
        </button>
      </fieldset>
      <label className="block text-[13px] font-medium">Rights and disclosure
        <textarea name="rights_text" rows={3} defaultValue={c.rights_text ?? ""} className={inputClass} />
        <span className="block text-[11px] font-normal text-ink-3">Shown on the invitation and on the creator page.</span>
      </label>
      <label className="block text-[13px] font-medium">Not-selected promo code (optional)
        <select name="not_selected_promo_id" defaultValue={c.not_selected_promo_id ?? ""} className={inputClass}>
          <option value="">None</option>
          {promos.map((p) => <option key={p.id} value={p.id}>{p.code}{p.status !== "active" ? ` (${p.status})` : ""}</option>)}
        </select>
        <span className="block text-[11px] font-normal text-ink-3">Sent with the not-selected email.</span>
      </label>
      {res && <div role={res.ok ? "status" : "alert"} data-testid="creator-settings-result">
        <Notice kind={res.ok ? "ok" : "error"}>{res.message}</Notice>
      </div>}
      <Save />
    </form>
  );
}
