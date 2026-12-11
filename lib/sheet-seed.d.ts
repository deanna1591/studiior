import type { FlexChipInput } from "@/components/member/flex-chip";

export const CHECKING_LINE: string;
export const SEED_KEYS: string[];

export type SheetSeed = {
  id: string;
  name: string;
  starts_at: string;
  ends_at: string | null;
  capacity: number;
  booked_count: number;
  waitlist_count: number | null;
  room: string | null;
  instructor: string | null;
  coach_avatar: string | null;
  coach_tba_name?: string | null;
  image_url: string | null;
  image_focus_x: number | null;
  image_focus_y: number | null;
  always_runs: boolean;
  flex_state: FlexChipInput | null;
};

export type SheetClock = { timeZone: string; timeFormat: "24h" | "12h"; waitlistEnabled: boolean };

export function seedProps(seed: SheetSeed | null, settings: SheetClock | null): {
  occ: {
    id: string; name: string; starts_at: string; ends_at: string | null; capacity: number;
    booked_count: number; waitlist_count: number | null; rooms: { name: string | null } | null;
    instructors: { display_name: string; bio: string | null; avatar_url: string | null; certifications: unknown } | null;
  };
  type: { name: string | null; description: string | null; image_url: string | null;
          image_focus_x: number | null; image_focus_y: number | null } | null;
  booking: null;
  timeZone: string;
  timeFormat: "24h" | "12h";
  waitlistEnabled: boolean;
  alwaysRuns: boolean;
  flexState: FlexChipInput | null;
  guest: { enabled: boolean; canInvite: boolean };
  freeFirst: { eligible: boolean; isFreeBooking: boolean };
  pending: null;
  checking: true;
} | null;
