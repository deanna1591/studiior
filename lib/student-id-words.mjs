// Decision 151, build 2. The words a student sees. Browser-safe (no node
// imports), so the screen and the node test share them. No em dashes.

export const STUDENT_ID_NOTICE = "Your photo is checked by an AI service and then deleted.";

function longDate(iso) {
  if (!iso) return "";
  const d = new Date(`${iso}T00:00:00Z`);
  if (Number.isNaN(d.getTime())) return "";
  return new Intl.DateTimeFormat("en-GB", { day: "numeric", month: "long", year: "numeric", timeZone: "UTC" }).format(d);
}

/** After an upload: what happened, in one or two sentences. */
export function studentResultMessage(result, { until = null, triesLeft = 0 } = {}) {
  switch (result) {
    case "pass":
      return `You're verified as a student until ${longDate(until)}.`;
    case "unsure":
      return "Thanks. Our team will take a quick look at your ID. You can book now, and please bring your ID to class.";
    case "fail":
      return triesLeft > 0
        ? `We couldn't read that as a current student ID. Please try another photo. You have ${triesLeft} ${triesLeft === 1 ? "try" : "tries"} left today.`
        : "We couldn't read that as a current student ID. Please bring your student ID to class and we'll check it at the desk.";
    default:
      return "Please bring your student ID to class and we'll check it at the desk.";
  }
}

/** The line for a student's standing state, before any upload this visit. */
export function studentStatusLine(status) {
  if (!status) return "";
  if (status.verified) return `Student verified until ${longDate(status.verified_until)}.`;
  if (status.waiting) return "Our team is taking a quick look at your ID. Please bring your ID to class.";
  if (status.rejected_today) return "We couldn't confirm your ID from the photo. Please bring it to class. You can upload a new photo tomorrow.";
  if (status.tries_left === 0) return "Please bring your student ID to class and we'll check it at the desk.";
  return "";
}

/** Has this student done the ID step, so the next step can show? (1 (e): they can book right away after uploading.) */
export function studentStepDone(status) {
  return !!status && (status.verified === true || status.uploaded === true);
}

export { longDate as studentLongDate };

// ---- Decision 151, build 5: the school list (8 (a), 8 (b)) ----

/** The last choice in the dropdown. Choosing it shows a text box. */
export const SCHOOL_OTHER = "Other";
const SCHOOL_MAX = 120;
const SCHOOL_LIST_MAX = 300;

/**
 * The Settings box, one school per line, to the list that is stored: trimmed,
 * in the order entered, without blank lines, repeats (capitals ignored), names
 * under 2 letters, or a line that says only "Other" (it is always offered).
 */
export function parseSchoolList(text) {
  const seen = new Set();
  const out = [];
  for (const raw of String(text ?? "").split(/\r?\n/)) {
    const name = raw.replace(/[\u0000-\u001f\u007f]/g, " ").replace(/\s+/g, " ").trim().slice(0, SCHOOL_MAX).trim();
    const key = name.toLowerCase();
    if (name.length < 2 || key === SCHOOL_OTHER.toLowerCase() || seen.has(key)) continue;
    seen.add(key);
    out.push(name);
    if (out.length >= SCHOOL_LIST_MAX) break;
  }
  return out;
}

/**
 * What the Student ID step offers: the studio's list in the order entered, or
 * null when there is no list, and the field stays a text box as before.
 * "Other" is added by the screen, last.
 */
export function schoolChoices(list) {
  if (!Array.isArray(list)) return null;
  const names = list.filter((s) => typeof s === "string" && s.trim().length >= 2).map((s) => s.trim());
  return names.length > 0 ? names : null;
}

/** The school to send: the choice, or what was typed after choosing "Other". */
export function schoolToSend(choice, typed) {
  return (choice === SCHOOL_OTHER || choice === "" || choice == null ? String(typed ?? "") : String(choice)).trim();
}
