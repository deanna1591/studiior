// Decision 90 (c): what the "Bring a guest" section saves. One switch. The
// retired members-only column (guest_invites_members_only) is never written,
// so its stored value stays as it was.
export function guestPassesPayload(fd) {
  return { guest_passes_enabled: String(fd.get("guest_passes_enabled") ?? "") === "on" };
}
