// Decision 126 item 1: the optimistic class sheet.
//
// Tapping a class opens its sheet at once from data the list already has. This
// module turns that list data (the "seed") into the sheet's first-paint props
// with NO fetched data: the member's booking, free class, guests, holds, dues,
// waiver and coverage are unknown until member_class_sheet answers, so the
// action card reads "Checking your booking…" over a disabled button and nothing
// else that depends on them is drawn. test/sheet-seed.test.mjs proves it.

export const CHECKING_LINE = "Checking your booking…";

/** The fields a list row hands the sheet. */
export const SEED_KEYS = [
  "id", "name", "starts_at", "ends_at", "capacity", "booked_count", "waitlist_count",
  "room", "instructor", "coach_avatar", "coach_tba_name", "image_url", "image_focus_x", "image_focus_y",
  "always_runs", "flex_state",
];

/**
 * First-paint props for ClassDetailBody from a seed and the studio's clock
 * settings (which the list already knows). Pure; reads nothing else.
 */
export function seedProps(seed, settings) {
  if (!seed || !seed.id || !seed.name || !seed.starts_at) return null;
  return {
    occ: {
      id: seed.id,
      name: seed.name,
      starts_at: seed.starts_at,
      ends_at: seed.ends_at ?? null,
      capacity: seed.capacity ?? 0,
      booked_count: seed.booked_count ?? 0,
      waitlist_count: seed.waitlist_count ?? 0,
      rooms: seed.room ? { name: seed.room } : null,
      coach_tba_name: seed.instructor ? null : (seed.coach_tba_name ?? null),
      instructors: seed.instructor
        ? { display_name: seed.instructor, bio: null, avatar_url: seed.coach_avatar ?? null, certifications: null }
        : null,
    },
    type: seed.image_url
      ? { name: seed.name, description: null, image_url: seed.image_url,
          image_focus_x: seed.image_focus_x ?? 50, image_focus_y: seed.image_focus_y ?? 50 }
      : null,
    booking: null,
    timeZone: settings?.timeZone ?? "UTC",
    timeFormat: settings?.timeFormat === "12h" ? "12h" : "24h",
    waitlistEnabled: settings?.waitlistEnabled ?? true,
    alwaysRuns: seed.always_runs === true,
    flexState: seed.flex_state ?? null,
    guest: { enabled: false, canInvite: false },
    freeFirst: { eligible: false, isFreeBooking: false },
    pending: null,
    checking: true,
  };
}
