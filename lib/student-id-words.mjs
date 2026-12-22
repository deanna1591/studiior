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
