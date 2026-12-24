"use client";

import { useState } from "react";

export type PickerMember = {
  member_id: string; first_name: string; last_name: string; classes: number; version: "full" | "short";
};

/** The eligible members, most classes first, with a box to narrow the list by name. */
export default function PreviewPicker({ seasonId, members }: { seasonId: string; members: PickerMember[] }) {
  const [q, setQ] = useState("");
  const needle = q.trim().toLowerCase();
  const shown = needle
    ? members.filter((m) => `${m.first_name} ${m.last_name}`.toLowerCase().includes(needle))
    : members;
  return (
    <div className="max-w-xl">
      <label className="mb-3 block">
        <span className="mb-1 block text-[12px] font-semibold uppercase tracking-wide text-ink-3">
          Member ({members.length})
        </span>
        <input type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search by name"
               className="w-full rounded-lg border border-line-2 bg-surface px-3 py-2.5 text-[16px] text-ink" />
      </label>
      <ul className="divide-y divide-line overflow-hidden rounded-xl border border-line bg-surface" data-testid="wrapped-picker">
        {shown.map((m) => (
          <li key={m.member_id} className="flex items-center">
            <a href={`/wrapped/${m.member_id}?season=${seasonId}`}
               className="flex min-w-0 flex-1 items-center justify-between gap-3 px-4 py-3">
              <span className="min-w-0 truncate text-[15px] text-ink">{[m.first_name, m.last_name].filter(Boolean).join(" ")}</span>
              <span className="shrink-0 text-[13px] text-ink-2">
                {m.classes} {m.classes === 1 ? "class" : "classes"} · {m.version === "full" ? "Full" : "Short"}
              </span>
            </a>
            {/* Build 6b: the email this member would be sent. Nothing is sent. */}
            <a href={`/wrapped/email?season=${seasonId}&kind=member&id=${m.member_id}`}
               className="shrink-0 border-l border-line px-3 py-3 text-[13px] text-ink underline" data-testid="wrapped-email-link">
              Preview the email
            </a>
          </li>
        ))}
        {shown.length === 0 && <li className="px-4 py-3 text-[14px] text-ink-2">No member matches that name.</li>}
      </ul>
    </div>
  );
}
