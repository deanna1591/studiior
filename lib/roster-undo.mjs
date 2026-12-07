// Decision 35 (e): on the coach roster, a no-show marked by mistake shows
// "Mark attended" once the class has started and until the day is finalised.
// staff_mark_attended decides; this only says when the button is drawn.
export function coachCanUndoNoShow(member, classStarted, finalised) {
  return !!member && !member.checked_in && member.booking_status === "no_show"
    && !!classStarted && !finalised;
}
