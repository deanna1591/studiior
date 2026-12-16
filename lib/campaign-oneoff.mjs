// Decision 112 (a): the "One-off emails" lists on the Campaigns page. Pure, so
// `node --test` runs it (test/campaign-oneoff.test.mjs): which list a campaign
// sits in, the situation label, and the sent list's counts.

import { GROUPS } from "./retention-groups.mjs";

/** The Decision 142 situations, as the composer names them. */
export const SITUATION_LABEL = {
  lapsed: "Lapsed: no class in 21 days",
  never_booked: "Signed up, never booked",
  unfinished_checkout: "Started a checkout, did not finish",
};

/** What a campaign's audience reads as in the lists. `picked`: the group its
 *  people were ticked in on the Retention page (Decision 106 (b)). */
export function situationLabel(audience, picked = null) {
  if (picked) return `${GROUPS[picked]?.title ?? "Retention"}, chosen by hand`;
  const s = audience && typeof audience === "object" ? audience.situation : null;
  if (s && SITUATION_LABEL[s]) return SITUATION_LABEL[s];
  const any = audience && typeof audience === "object"
    && (audience.plan_state || audience.health || audience.joined_days);
  return any ? "Filtered" : "Everyone who said yes to news";
}

/** The three lists. "sending" sits with sent; "cancelled" is not listed. */
export function groupCampaigns(rows) {
  const drafts = [], scheduled = [], sent = [];
  for (const r of rows ?? []) {
    if (r.status === "draft") drafts.push(r);
    else if (r.status === "scheduled") scheduled.push(r);
    else if (r.status === "sent" || r.status === "sending") sent.push(r);
  }
  const t = (x) => Date.parse(x ?? "") || 0;
  drafts.sort((a, b) => t(b.updated_at) - t(a.updated_at));
  scheduled.sort((a, b) => t(a.scheduled_for) - t(b.scheduled_for));
  sent.sort((a, b) => t(b.sent_at ?? b.updated_at) - t(a.sent_at ?? a.updated_at));
  return { drafts, scheduled, sent };
}

export const AFTER_DAYS = 14;

/**
 * Counts for one sent campaign.
 * recipients: [{ member_id, status }] where status is the notification's status;
 * bookings: [{ member_id, booked_at }]; payments: [{ member_id, paid_at }].
 * Booked or bought after = distinct recipients with one in [sent_at, sent_at + 14 days].
 */
export function sentStats(campaign, recipients, bookings, payments) {
  const start = Date.parse(campaign.sent_at ?? campaign.scheduled_for ?? "");
  const end = start + AFTER_DAYS * 86400000;
  const inWindow = (iso) => {
    const x = Date.parse(iso ?? "");
    return Number.isFinite(start) && x >= start && x <= end;
  };
  const who = new Set((recipients ?? []).map((r) => r.member_id));
  const sentN = (recipients ?? []).filter((r) => r.status === "sent" || r.status === "delivered").length;
  const deliveredN = (recipients ?? []).filter((r) => r.status === "delivered").length;
  const booked = new Set((bookings ?? []).filter((b) => who.has(b.member_id) && inWindow(b.booked_at)).map((b) => b.member_id));
  const bought = new Set((payments ?? []).filter((p) => who.has(p.member_id) && inWindow(p.paid_at)).map((p) => p.member_id));
  return { sent: sentN, delivered: deliveredN, booked: booked.size, bought: bought.size };
}
