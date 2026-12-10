// Decision 90 (b): the Bring a friend lines, in plain functions so the class
// page, the checkout and the staff profile say the same thing.

/** (14) A bracketed part at the end of a plan's name is dropped. The database's
 *  friend_plan_name does the same for the refusal sentence. */
export function friendPlanName(name) {
  const full = String(name ?? "").trim();
  return full.replace(/\s*\([^()]*\)\s*$/, "").trim() || full;
}

/** (7), (15) What the card shows: null when the studio does not offer it. */
export function friendCard(invite) {
  if (!invite?.enabled) return null;
  const plan = friendPlanName(invite.plan_name) || "package";
  if (invite.state === "available") {
    return { open: true, line: `Bring a friend (1 left with your ${plan})` };
  }
  if (invite.state === "used") {
    return { open: false, line: `Your friend invite for ${plan} is used. Buy your next package to bring another friend.` };
  }
  return { open: false, line: "Bring a friend comes with a class pack or membership." };
}

/** One staff line for a package's invite: what it is now, and what came back. */
export function friendInviteStatus(row) {
  const who = row.friend_first ? ` (${row.friend_first})` : "";
  const now = row.state === "used" ? `Used${who}`
    : row.state === "held" ? `Held${who}, fee not paid yet`
    : row.state === "available" ? "Available"
    : "Ended, not used";
  return row.returned > 0 ? `${now} · returned ${row.returned === 1 ? "once" : `${row.returned} times`}` : now;
}
