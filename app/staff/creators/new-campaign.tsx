"use client";

import { useEffect } from "react";
import { useFormState } from "react-dom";
import { useRouter } from "next/navigation";
import { buttonClass, inputClass } from "@/components/ui";
import { createCampaign } from "./actions";

/** Decision 134: start a campaign by name; every setting starts at its default. */
export default function NewCampaignForm() {
  const [res, action] = useFormState(createCampaign, null);
  const router = useRouter();
  useEffect(() => {
    if (res?.ok && res.id) router.push(`/creators/${res.id}`);
  }, [res, router]);
  return (
    <form action={action} className="flex flex-wrap items-end gap-2">
      <label className="min-w-[240px] flex-1">
        <span className="mb-1.5 block text-[13px] font-medium text-ink">New campaign</span>
        <input name="name" required maxLength={80} placeholder="Creator Collab 2027" className={inputClass} />
      </label>
      <button type="submit" className={buttonClass}>Start campaign</button>
      {res && !res.ok && <p className="w-full text-[12.5px] text-coral">{res.message}</p>}
    </form>
  );
}
