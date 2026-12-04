"use client";

import { useFormState } from "react-dom";
import { buttonQuietClass, inputClass } from "@/components/ui";
import { setCampaignStatus, setRoundCap } from "../actions";

/** Decision 134: edit this month's or next month's seat cap. */
export function CapForm({ campaignId, month, cap }: { campaignId: string; month: string; cap: number }) {
  const [res, action] = useFormState(setRoundCap, null);
  return (
    <form action={action} className="mt-2 flex items-center gap-2">
      <input type="hidden" name="campaign_id" value={campaignId} />
      <input type="hidden" name="month" value={month} />
      <label className="text-[12px] text-ink-2">Cap</label>
      <input name="cap" type="number" min={1} max={1000} defaultValue={cap} className={`${inputClass} w-20`} />
      <button type="submit" className={buttonQuietClass}>Save</button>
      {res && <span className={`text-[12px] ${res.ok ? "text-ink-3" : "text-coral"}`}>{res.message}</span>}
    </form>
  );
}

/** Open, pause or close. Closing asks once, because it ends unused free classes. */
export function StatusButtons({ campaignId, status }: { campaignId: string; status: string }) {
  const [res, action] = useFormState(setCampaignStatus, null);
  const btn = (to: string, label: string) => (
    <button type="submit" name="status" value={to} disabled={status === to} className={buttonQuietClass}
      onClick={(e) => {
        if (to === "closed" && !window.confirm("Close this campaign? Invite links stop working and unused free classes end today.")) {
          e.preventDefault();
        }
      }}>
      {label}
    </button>
  );
  return (
    <form action={action} className="flex flex-wrap items-center gap-2">
      <input type="hidden" name="campaign_id" value={campaignId} />
      {btn("open", "Open")}
      {btn("paused", "Pause")}
      {btn("closed", "Close")}
      {res && <span className={`text-[12px] ${res.ok ? "text-ink-3" : "text-coral"}`}>{res.message}</span>}
    </form>
  );
}
