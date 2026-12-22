"use client";

import { useState, useTransition } from "react";
import { accentSolid } from "@/lib/accent-pair";
import { shrinkUnderBytes } from "@/lib/image-shrink";
import {
  SCHOOL_OTHER, STUDENT_ID_NOTICE, schoolChoices, schoolToSend, studentStatusLine, type StudentStatus,
} from "@/lib/student-id-words";
import { checkStudentId, type StudentCheckState } from "./student-actions";

// The same numbers as lib/student-id.mjs, which is server-only (node crypto).
const MAX_PX = 1600;
const MAX_BYTES = 700_000;

/**
 * Decision 151, build 2: "I'm a student", the school, and a photo of the ID.
 * The photo is shrunk on the phone first (long side 1600 px, JPEG, under
 * 700 KB) so it fits the server's 1 MB request limit and costs less to check.
 * After any answer the page reloads and the next step shows (1 (e)).
 *
 * Build 5 (8 (b)): when the studio has a school list the school is a dropdown
 * of it, in the order entered, with "Other" last, and "Other" shows a text box.
 * With no list the field is the text box it always was. What is sent is the
 * same one school name either way.
 */
export function StudentIdStep({ status, school = "", schools = null }: {
  status: StudentStatus; school?: string; schools?: string[] | null;
}) {
  const [state, setState] = useState<StudentCheckState>(null);
  const [busy, start] = useTransition();
  const [picked, setPicked] = useState<File | null>(null);
  const [tick, setTick] = useState(false);
  const [schoolName, setSchoolName] = useState(school);
  const choices = schoolChoices(schools);
  const [choice, setChoice] = useState("");
  const chosen = choices ? schoolToSend(choice, schoolName) : schoolName.trim();
  const standing = studentStatusLine(status);

  if (!status.can_upload) {
    return standing ? (
      <div className="m-card p-4" data-testid="student-status">
        <p className="m-micro text-ink-3">Student ID</p>
        <p className="m-sub mt-0.5 text-ink">{standing}</p>
      </div>
    ) : null;
  }

  const send = () => {
    setState(null);
    if (!tick) { setState({ ok: false, message: "Please tick that you're a student." }); return; }
    if (choices && choice === "") { setState({ ok: false, message: "Please choose your school." }); return; }
    if (chosen.length < 2) { setState({ ok: false, message: "Please enter your school." }); return; }
    if (!picked) { setState({ ok: false, message: "Please add a photo of your student ID." }); return; }
    start(async () => {
      let small: File;
      try {
        small = await shrinkUnderBytes(picked, { maxPx: MAX_PX, maxBytes: MAX_BYTES });
      } catch {
        setState({ ok: false, message: "We could not read that photo. Please take a new one." });
        return;
      }
      if (small.size > MAX_BYTES + 100_000) {
        setState({ ok: false, message: "That photo is too large to send. Please take a new photo of just the ID." });
        return;
      }
      const fd = new FormData();
      fd.set("is_student", "on");
      fd.set("school", chosen);
      fd.set("photo", small, "student-id.jpg");
      let r: StudentCheckState;
      try {
        r = await checkStudentId(fd);
      } catch {
        r = { ok: false, message: "We could not send your photo. Please check your connection and try again." };
      }
      setState(r);
      // Any answer moves the student on; a fail with tries left stays to try again.
      if (r?.result && r.result !== "fail") setTimeout(() => window.location.reload(), 2200);
      else if (r?.result === "fail") { setPicked(null); setTimeout(() => window.location.reload(), 3500); }
    });
  };

  return (
    <div className="m-card p-4" data-testid="student-step">
      <p className="text-[15px] font-semibold text-ink">Your student ID</p>
      <p className="m-sub mt-0.5 text-ink-2">
        Bestie Pass is for students. Add a clear photo of your student ID, showing your name and the date.
      </p>
      <label className="mt-3 flex items-start gap-2.5 text-[14px] leading-5 text-ink">
        <input type="checkbox" checked={tick} onChange={(e) => setTick(e.target.checked)} className="mt-0.5" />
        <span>I&rsquo;m a student</span>
      </label>
      {choices ? (
        <>
          <label className="mt-3 block">
            <span className="m-micro text-ink-3">Your school</span>
            <select value={choice} onChange={(e) => setChoice(e.target.value)} data-testid="student-school-select"
                    className="mt-1 w-full rounded-xl border border-line bg-surface px-3 py-2.5 text-[15px] text-ink">
              <option value="">Choose your school</option>
              {choices.map((s) => <option key={s} value={s}>{s}</option>)}
              <option value={SCHOOL_OTHER}>{SCHOOL_OTHER}</option>
            </select>
          </label>
          {choice === SCHOOL_OTHER && (
            <label className="mt-3 block">
              <span className="m-micro text-ink-3">Your school&rsquo;s name</span>
              <input type="text" value={schoolName} onChange={(e) => setSchoolName(e.target.value)} maxLength={120}
                     placeholder="School, college or university" autoComplete="organization"
                     data-testid="student-school-other"
                     className="mt-1 w-full rounded-xl border border-line bg-surface px-3 py-2.5 text-[15px] text-ink" />
            </label>
          )}
        </>
      ) : (
        <label className="mt-3 block">
          <span className="m-micro text-ink-3">Your school</span>
          <input type="text" value={schoolName} onChange={(e) => setSchoolName(e.target.value)} maxLength={120}
                 placeholder="School, college or university" autoComplete="organization"
                 className="mt-1 w-full rounded-xl border border-line bg-surface px-3 py-2.5 text-[15px] text-ink" />
        </label>
      )}
      <label className="mt-3 block">
        <span className="m-micro text-ink-3">Photo of your student ID</span>
        <input type="file" accept="image/jpeg,image/png,image/webp,image/heic,image/heif"
               onChange={(e) => setPicked(e.target.files?.[0] ?? null)}
               className="mt-1 block w-full text-[14px] text-ink" />
      </label>
      <p className="m-micro mt-2 text-ink-3" data-testid="student-notice">{STUDENT_ID_NOTICE}</p>
      {standing && !state && <p className="m-sub mt-2 text-ink-2">{standing}</p>}
      {state && (
        <p className={`m-sub mt-2 ${state.ok ? "text-ink" : "text-coral"}`} data-testid="student-result">{state.message}</p>
      )}
      <button type="button" onClick={send} disabled={busy} style={accentSolid()}
              className="m-action m-press mt-3 flex w-full items-center justify-center rounded-xl text-[16px] font-semibold disabled:opacity-60">
        {busy ? "Checking your ID…" : "Send my student ID"}
      </button>
      <p className="m-micro mt-2 text-ink-3">
        You have <span className="num">{status.tries_left}</span> {status.tries_left === 1 ? "try" : "tries"} left today.
      </p>
    </div>
  );
}
