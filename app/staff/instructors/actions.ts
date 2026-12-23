"use server";

import { revalidatePath } from "next/cache";
import { createClient } from "@/lib/supabase/server";
import { getStaffContext } from "@/lib/auth";

export type PhotoResult = { ok: boolean; message: string };

const BUCKET = "instructor-photos";

/** The object path inside our bucket, or null for an external/blank url. */
function pathInBucket(url: string | null): string | null {
  if (!url) return null;
  const marker = `/${BUCKET}/`;
  const i = url.indexOf(marker);
  return i === -1 ? null : url.slice(i + marker.length);
}

/**
 * Decision 60 — a manager uploads an instructor's photo. The browser has
 * already shrunk it to a small square JPEG; this stores it and writes the
 * PUBLIC url into instructors.avatar_url. The storage policy (manager of the
 * path's studio, or the instructor themselves) is the boundary — the server
 * client carries the user session, so a refused write raises here.
 */
export async function uploadInstructorPhoto(
  instructorId: string,
  fd: FormData,
): Promise<PhotoResult> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const file = fd.get("photo") as File | null;
  if (!file || file.size === 0) return { ok: false, message: "Choose a photo first." };
  // The browser shrinks to well under 200 KB; this is a sanity ceiling on what
  // actually arrives, not the 5 MB original limit (that is checked client-side).
  if (file.size > 2_000_000) return { ok: false, message: "That photo is too large after shrinking — try another." };
  if (!["image/png", "image/jpeg", "image/webp"].includes(file.type)) {
    return { ok: false, message: "JPEG, PNG or WebP." };
  }

  const supabase = createClient();
  // Confirm the instructor is in this studio and read the url we may replace.
  const { data: inst } = await supabase.from("instructors")
    .select("id, avatar_url").eq("id", instructorId).eq("studio_id", ctx.studioId).maybeSingle();
  if (!inst) return { ok: false, message: "That instructor is not in this studio." };

  const ext = file.type === "image/png" ? "png" : file.type === "image/webp" ? "webp" : "jpg";
  const path = `${ctx.studioId}/${instructorId}/${Date.now()}.${ext}`;
  const up = await supabase.storage.from(BUCKET).upload(path, file, { cacheControl: "31536000, immutable", upsert: false });
  if (up.error) {
    return /row-level security|Unauthorized|denied/i.test(up.error.message)
      ? { ok: false, message: "You cannot set this instructor's photo." }
      : { ok: false, message: up.error.message };
  }

  const { data: pub } = supabase.storage.from(BUCKET).getPublicUrl(path);
  const { data, error } = await supabase.from("instructors")
    .update({ avatar_url: pub.publicUrl }).eq("id", instructorId).select("id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "The photo uploaded but the instructor could not be updated." };

  // Best-effort: drop the previous object if it was ours, so re-uploads do not
  // leave orphans. A failure here never blocks the new photo.
  const old = pathInBucket(inst.avatar_url);
  if (old && old !== path) await supabase.storage.from(BUCKET).remove([old]);

  revalidatePath(`/instructors/${instructorId}`);
  revalidatePath("/instructors");
  return { ok: true, message: "Photo updated." };
}

/** Decision 60 — clear the photo and delete the object (if it was ours). */
export async function removeInstructorPhoto(instructorId: string): Promise<PhotoResult> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };

  const supabase = createClient();
  const { data: inst } = await supabase.from("instructors")
    .select("id, avatar_url").eq("id", instructorId).eq("studio_id", ctx.studioId).maybeSingle();
  if (!inst) return { ok: false, message: "That instructor is not in this studio." };

  const { data, error } = await supabase.from("instructors")
    .update({ avatar_url: null }).eq("id", instructorId).select("id");
  if (error) return { ok: false, message: error.message };
  if (!data?.length) return { ok: false, message: "You cannot change this instructor's photo." };

  const old = pathInBucket(inst.avatar_url);
  if (old) await supabase.storage.from(BUCKET).remove([old]);

  revalidatePath(`/instructors/${instructorId}`);
  revalidatePath("/instructors");
  return { ok: true, message: "Photo removed." };
}

/**
 * Decision 152 (11), build 4 — a coach's Wrapped poster and its style.
 *
 * The poster is stored beside the coach's photo (same bucket, same folder, so
 * the same storage policy is the boundary) and its public url is written by
 * wrapped_set_coach_image, which is owners and managers only and leaves an
 * audit row. With no poster the Wrapped slide shows the large face card.
 */
export type PosterState = { ok: boolean; message: string } | null;

export async function saveCoachPoster(_prev: PosterState, fd: FormData): Promise<PosterState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const instructorId = String(fd.get("instructor_id") ?? "").trim();
  const style = String(fd.get("style") ?? "").trim();
  const file = fd.get("poster") as File | null;
  if (!instructorId) return { ok: false, message: "No coach." };
  if (style !== "pink" && style !== "silver") return { ok: false, message: "Choose Pink or Silver." };

  const supabase = createClient();
  const fields: { style: string; poster_url?: string } = { style };
  let newPath: string | null = null;
  if (file && file.size > 0) {
    if (file.size > 3_000_000) return { ok: false, message: "That poster is too large after shrinking. Try another." };
    if (!["image/png", "image/jpeg", "image/webp"].includes(file.type)) {
      return { ok: false, message: "JPEG, PNG or WebP." };
    }
    const ext = file.type === "image/png" ? "png" : file.type === "image/webp" ? "webp" : "jpg";
    newPath = `${ctx.studioId}/${instructorId}/poster-${Date.now()}.${ext}`;
    const up = await supabase.storage.from(BUCKET).upload(newPath, file, { cacheControl: "31536000, immutable", upsert: false });
    if (up.error) {
      return /row-level security|Unauthorized|denied/i.test(up.error.message)
        ? { ok: false, message: "Only owners and managers set a coach's poster." }
        : { ok: false, message: up.error.message };
    }
    fields.poster_url = supabase.storage.from(BUCKET).getPublicUrl(newPath).data.publicUrl;
  }

  const { data, error } = await supabase.rpc("wrapped_set_coach_image", { p_instructor_id: instructorId, p_fields: fields });
  if (error) {
    if (newPath) await supabase.storage.from(BUCKET).remove([newPath]);
    if ((error.code ?? "") === "PT403") return { ok: false, message: "Only owners and managers set a coach's poster." };
    return { ok: false, message: error.message };
  }
  const old = pathInBucket((data as { old_poster_url?: string | null } | null)?.old_poster_url ?? null);
  if (newPath && old && old !== newPath) await supabase.storage.from(BUCKET).remove([old]);
  revalidatePath(`/instructors/${instructorId}`);
  return { ok: true, message: newPath ? "Poster saved." : "Style saved." };
}

export async function removeCoachPoster(_prev: PosterState, fd: FormData): Promise<PosterState> {
  const ctx = await getStaffContext();
  if (!ctx) return { ok: false, message: "Not signed in." };
  const instructorId = String(fd.get("instructor_id") ?? "").trim();
  if (!instructorId) return { ok: false, message: "No coach." };
  const supabase = createClient();
  const { data, error } = await supabase.rpc("wrapped_set_coach_image", {
    p_instructor_id: instructorId, p_fields: { poster_url: null },
  });
  if (error) {
    if ((error.code ?? "") === "PT403") return { ok: false, message: "Only owners and managers set a coach's poster." };
    return { ok: false, message: error.message };
  }
  const old = pathInBucket((data as { old_poster_url?: string | null } | null)?.old_poster_url ?? null);
  if (old) await supabase.storage.from(BUCKET).remove([old]);
  revalidatePath(`/instructors/${instructorId}`);
  return { ok: true, message: "Poster removed. Wrapped shows the large face card." };
}
