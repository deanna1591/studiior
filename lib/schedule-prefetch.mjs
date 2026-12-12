// Decision 126 (c) part 4: the previous and next period are fetched ahead only
// when somebody shows they are about to press Back or Next (the pointer rests
// on the button, or the keyboard focuses it). Never on a touch device, where
// there is no hover and a focus is the tap itself. Before this the calendar
// fetched both neighbours on every render, which made each navigation three
// full page renders on the server.

/**
 * Which way a toolbar button goes: -1 for Back, 1 for Next, 0 for anything else.
 * The labels are react-big-calendar's own ("Back", "Next").
 */
export function navDirection(label) {
  const t = String(label ?? "").trim().toLowerCase();
  if (t === "back") return -1;
  if (t === "next") return 1;
  return 0;
}

/**
 * The URL to prefetch, or null when nothing should be fetched.
 *   kind         "pointer" (pointerover) or "focus"
 *   pointerType  the pointer event's type ("mouse", "pen", "touch"); for a focus, the
 *                type of the last pointer that went down ("" when it was the keyboard)
 *   hoverCapable the device has a real hover (matchMedia "(hover: hover) and (pointer: fine)")
 *   view         "day" | "week" | "month" (a month is a variable jump and is not fetched ahead, as before)
 *   target       the anchor date of the period that button leads to
 */
export function prefetchOnIntent({ kind, pointerType, hoverCapable, view, target, instructorParam }) {
  if (!hoverCapable) return null;
  // A finger on a screen that also has a mouse: the pointer event says "touch",
  // and the focus that follows a tap carries the last pointer's type.
  if (pointerType === "touch") return null;
  if (kind !== "pointer" && kind !== "focus") return null;
  if (view !== "day" && view !== "week") return null;
  if (!target) return null;
  const f = instructorParam ? `&instructor=${encodeURIComponent(instructorParam)}` : "";
  return `/schedule?d=${target}&view=${view}${f}`;
}
