export type FriendInvite = {
  enabled: boolean; state: "available" | "used" | "no_package"; available: number; plan_name: string | null;
};
export type FriendInviteRow = {
  membership_id: string; plan_name: string; period_start: string | null; ends_at: string | null;
  active: boolean; state: "available" | "held" | "used" | "ended";
  friend_first: string | null; class_at: string | null; returned: number;
};
export function friendPlanName(name: string | null | undefined): string;
export function friendCard(invite: FriendInvite | null | undefined): { open: boolean; line: string } | null;
export function friendInviteStatus(row: FriendInviteRow): string;
