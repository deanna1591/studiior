"use client";

import { useState } from "react";
import { useFormState } from "react-dom";
import { buttonClass, inputClass } from "@/components/ui";
import { IMPORT_FIELDS, autoMap, parseCsvText } from "@/lib/creator";
import { importCsv } from "../actions";

/**
 * Decision 134: upload the CSV, check the column mapping (Reform's Webflow
 * export maps by itself), import. The report lists the duplicates in the file
 * (newest kept) and every row imported as needs review; nothing is dropped
 * silently. Re-importing the same or a longer export adds only the new rows.
 */
export default function ImportCard({ campaignId }: { campaignId: string }) {
  const [res, action] = useFormState(importCsv, null);
  const [headers, setHeaders] = useState<string[] | null>(null);
  const [auto, setAuto] = useState<Record<string, number>>({});

  async function onFile(f: File | undefined) {
    if (!f) { setHeaders(null); return; }
    const head = parseCsvText((await f.slice(0, 64_000).text()))[0] ?? [];
    setHeaders(head);
    setAuto(autoMap(head));
  }

  return (
    <div className="rounded border border-line bg-surface px-4 py-3">
      <form action={action} className="space-y-3">
        <input type="hidden" name="campaign_id" value={campaignId} />
        <input type="file" name="file" accept=".csv,text/csv" required
               onChange={(e) => onFile(e.target.files?.[0])} className="text-[13px]" />
        {headers && (
          <div className="grid gap-2 sm:grid-cols-2">
            {IMPORT_FIELDS.map((f) => (
              <label key={f.key} className="flex items-center justify-between gap-2 text-[13px]">
                <span className="text-ink">{f.label}</span>
                <select name={`map_${f.key}`} defaultValue={auto[f.key] != null ? String(auto[f.key]) : "-"}
                        className={`${inputClass} max-w-[200px]`}>
                  <option value="-">Not in this file</option>
                  {headers.map((h, i) => <option key={i} value={String(i)}>{h || `Column ${i + 1}`}</option>)}
                </select>
              </label>
            ))}
            <p className="text-[12px] text-ink-3 sm:col-span-2">
              Instagram becomes @handle. A reel or post link in that column is flagged, not mapped. Columns not
              listed here (such as IP Address) are not imported.
            </p>
          </div>
        )}
        <button type="submit" className={buttonClass}>Import</button>
      </form>
      {res && !res.ok && <p className="mt-2 text-[12.5px] text-coral">{res.message}</p>}
      {res && res.ok && (
        <div className="mt-3 text-[13px] text-ink-2">
          <p className="font-medium text-ink">{res.message}</p>
          {res.report.duplicates.length > 0 && (
            <>
              <p className="mt-2 text-[12px] uppercase tracking-wide text-ink-3">Duplicates in the file (newest kept)</p>
              <ul className="list-disc pl-5">
                {res.report.duplicates.map((d) => (
                  <li key={d.line}>Row {d.line}, {d.name || "no name"}: same {d.by} as row {d.kept_line}</li>
                ))}
              </ul>
            </>
          )}
          {res.report.review.length > 0 && (
            <>
              <p className="mt-2 text-[12px] uppercase tracking-wide text-ink-3">Imported as needs review</p>
              <ul className="list-disc pl-5">
                {res.report.review.map((r) => <li key={r.line}>Row {r.line}, {r.name || "no name"}: {r.reason}</li>)}
              </ul>
            </>
          )}
        </div>
      )}
    </div>
  );
}
