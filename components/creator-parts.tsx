"use client";

import { useEffect, useState } from "react";
import { prepareCreatorShot } from "@/lib/browser-image";
import { looksLikeProfile, PROFILE_HINT, STAFF_PROFILE_HINT } from "@/lib/creator-link";
import { createClient } from "@/lib/supabase/client";

/**
 * Decisions 134 (n) and (o): the pieces the creator's form and the staff
 * "Add for them" form share, so a screenshot and a link behave the same in both.
 */
export const SHOT_ACCEPT = "image/jpeg,image/png,image/webp,image/heic,image/heif";
export const SHOT_UNREADABLE = "That picture could not be read. Please take a screenshot (PNG or JPEG) and try again.";
const BUCKET = "creator-uploads";

/** Upload one screenshot into the creator's own folder; returns its path. */
export async function uploadShot(
  file: File, { studioId, campaignId, applicantId }: { studioId: string; campaignId: string; applicantId: string }, kind: string,
): Promise<string> {
  let prepared: File;
  try {
    prepared = await prepareCreatorShot(file);
  } catch {
    throw new Error(SHOT_UNREADABLE);
  }
  const path = `${studioId}/${campaignId}/${applicantId}/${kind}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}.jpg`;
  const up = await createClient().storage.from(BUCKET).upload(path, prepared, { upsert: false, contentType: "image/jpeg" });
  if (up.error) throw new Error("That screenshot did not upload. Try again.");
  return path;
}

/**
 * One screenshot: saved ones by their signed link, a just-chosen one drawn from
 * the file itself. A chosen picture the browser cannot draw calls onUnreadable,
 * so the form can say so at once and let another be picked.
 */
export function Thumb({ url, file, label, onRemove, onUnreadable }: {
  url?: string; file?: File | null; label: string; onRemove?: () => void; onUnreadable?: () => void;
}) {
  const [picked, setPicked] = useState<string | null>(null);
  useEffect(() => {
    if (!file) { setPicked(null); return; }
    const u = URL.createObjectURL(file);
    setPicked(u);
    return () => URL.revokeObjectURL(u);
  }, [file]);
  const box = "h-24 w-16 rounded-md border border-line";
  return (
    <span className="relative inline-block">
      {file ? (
        picked ? (
          // eslint-disable-next-line @next/next/no-img-element
          <img src={picked} alt={label} className={`${box} object-cover`} onError={onUnreadable} />
        ) : <span className={`${box} block`} />
      ) : url ? (
        <a href={url} target="_blank" rel="noopener noreferrer">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={url} alt={label} className={`${box} object-cover`} />
        </a>
      ) : (
        <span className={`${box} flex items-center justify-center text-[11px] text-ink-3`}>Saved</span>
      )}
      {onRemove && (
        <button type="button" onClick={onRemove} aria-label={`Remove ${label}`}
          className="absolute -right-2 -top-2 h-6 w-6 rounded-full border border-line-2 bg-surface text-[13px] leading-none text-ink">×</button>
      )}
    </span>
  );
}

/** Decision 134 (n): a gentle line under a link field. It never stops a submit. */
export function ProfileHint({ value, staff = false }: { value: string; staff?: boolean }) {
  if (!looksLikeProfile(value)) return null;
  return <span className="mt-1 block text-[13px] leading-[18px] text-ink-2" data-testid="profile-hint">{staff ? STAFF_PROFILE_HINT : PROFILE_HINT}</span>;
}
