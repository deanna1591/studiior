"use server";

import { revalidatePath } from "next/cache";
import { getMemberContext } from "@/lib/auth";
import { createClient } from "@/lib/supabase/server";
import { askAi, aiEnv, aiReady } from "@/lib/ai-server";
import { deriveDispatchKey } from "@/lib/push";
import {
  readStudentAnswer, signStudentResult, studentIdRequest, studentPhotoProblem, type StudentAnswer,
} from "@/lib/student-id";
import { studentResultMessage } from "@/lib/student-id-words";

export type StudentCheckState = {
  ok: boolean;
  /** pass, unsure, fail, or desk (bring the ID to class). */
  result?: "pass" | "unsure" | "fail" | "desk";
  message: string;
} | null;

const today = (timeZone: string) => {
  const p = Object.fromEntries(new Intl.DateTimeFormat("en-US", {
    timeZone, year: "numeric", month: "2-digit", day: "2-digit",
  }).formatToParts(new Date()).map((x) => [x.type, x.value]));
  return `${p.year}-${p.month}-${p.day}`;
};

/**
 * Decision 151, build 2: one student ID check, for the signed-in member only.
 *
 * How the photo is handled with no service-role key (5 (a), 5 (b)):
 *  - It arrives in this request and is read here, in memory. It is sent to the
 *    AI helper and nowhere else. It is never logged.
 *  - A pass or a fail photo is never stored.
 *  - Only when a person must look (unsure, the AI unavailable, the cap reached)
 *    is it saved to the private bucket, with the member's own session, at the
 *    one path their check allows. The member cannot read or delete it after.
 *  - Staff delete it later with their own session.
 *
 * The answer is saved through the member's session too, so it is signed with
 * the studio's dispatch key: the database believes a pass only with a good
 * signature, and a member calling it directly can at most reach the staff list.
 */
export async function checkStudentId(fd: FormData): Promise<StudentCheckState> {
  const ctx = await getMemberContext();
  if (!ctx) return { ok: false, message: "You are not signed in." };
  if (String(fd.get("is_student") ?? "") !== "on") {
    return { ok: false, message: "Please tick that you're a student." };
  }
  const school = String(fd.get("school") ?? "").trim();
  if (school.length < 2) return { ok: false, message: "Please enter your school." };
  const file = fd.get("photo");
  const photo = file instanceof File ? file : null;
  const problem = studentPhotoProblem(photo);
  if (problem || !photo) return { ok: false, message: problem ?? "Please add a photo of your student ID." };

  const supabase = createClient();
  const { data: begun, error: beginError } = await supabase.rpc("student_check_begin", {
    p_studio_id: ctx.studioId, p_school: school,
  });
  const b = begun as { id: string; path: string; name: string } | null;
  if (beginError || !b?.id) {
    if (beginError?.code === "PT409") return { ok: false, message: beginError.message };
    return { ok: false, message: "We could not start the check. Please try again." };
  }

  const bytes = Buffer.from(await photo.arrayBuffer());
  let keyHex: string | null = null;
  try { keyHex = deriveDispatchKey(aiEnv().INTEGRATIONS_ENCRYPTION_KEY ?? "", ctx.studioId); } catch { keyHex = null; }

  // The AI check. Without a key to sign the answer there is no point asking.
  let answer: StudentAnswer = { result: "unsure", school: null, expires: null };
  let reason: "ai_unsure" | "ai_unavailable" | "ai_cap" = "ai_unavailable";
  if (keyHex && aiReady()) {
    const r = await askAi(supabase, ctx.studioId, "student_id", studentIdRequest({
      name: b.name, school, today: today(ctx.timeZone), base64: bytes.toString("base64"), mediaType: photo.type,
    }));
    if (r.ok) {
      answer = readStudentAnswer(r.message);
      reason = "ai_unsure";
    } else {
      reason = r.error === "ai_cap" ? "ai_cap" : "ai_unavailable";
    }
  }

  // A person must look: save the photo for the staff list. If it cannot be
  // saved there is nothing to look at, and the desk checks the ID instead.
  if (answer.result === "unsure") {
    await supabase.storage.from("student-ids").upload(b.path, bytes, {
      contentType: "image/jpeg", upsert: false, cacheControl: "0",
    });
  }

  const signed = keyHex
    ? signStudentResult(keyHex, Date.now(), b.id, answer.result, answer.school, answer.expires)
    : { ts: null, sig: null };
  const { data: saved, error: saveError } = await supabase.rpc("student_check_finish", {
    p_id: b.id, p_result: answer.result, p_school: answer.school, p_expires: answer.expires,
    p_reason: answer.result === "unsure" ? reason : null, p_ts: signed.ts, p_sig: signed.sig,
  } as never);
  if (saveError) return { ok: false, message: "We could not save the check. Please try again." };
  const s = saved as { result: "pass" | "unsure" | "fail" | "desk"; verified_until?: string; tries_left?: number };

  revalidatePath("/bestie");
  return {
    ok: s.result !== "fail",
    result: s.result,
    message: studentResultMessage(s.result, { until: s.verified_until ?? null, triesLeft: s.tries_left ?? 0 }),
  };
}
