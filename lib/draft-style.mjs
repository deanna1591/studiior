// Decision 149 (b): how every AI-written member draft sounds, and what it may
// not say. Pure, so a node test pins it. Used by the Do it now drafts, the
// Retention emails and the WhatsApp message.

/** The rules the AI is given. They win over the Studio voice text. */
export const STYLE = `Style, which wins over anything said about how the studio speaks:
- Open with the benefit: how class feels, or what they gain. Make it exciting, like a friend who cannot wait to see them in class.
- Make them want to act today. Create urgency only from the facts listed below, and use at least one when there is one. Never claim classes are full, filling up or nearly gone.
- Ask for one thing only, with a strong verb.
- Never soften the ask. Never write "kita-kits", "no pressure", "no rush", "whenever you are ready", "at your own pace" or anything like them.`;

const SOFT = [
  /kita\s*-?\s*kits/i,
  /\b(no|zero|without( any)?|never any)\s+(pressure|rush|hurry|obligations?|strings)\b/i,
  /\bno worries\b/i, /\btake your time\b/i, /\b(at|in) your own (pace|time)\b/i,
  /\b(when|whenever|if|once)\s+(you're|you are|you feel)\s+(\w+\s+)?ready\b/i,
  /\bwhenever (it )?(suits|works|you like|you want|you feel)\b/i,
  /\bif you (feel like it|fancy)\b/i, /\b(okay|ok|fine|alright) if (not|you)\b/i, /\bif not,? (that's|that is|it's|no)\b/i,
  /\beasy to say no\b/i, /\b(it's|it is|totally|entirely) up to you\b/i,
];
const straight = (t) => String(t ?? "").replace(/[‘’]/g, "'");
/** A phrase that takes the ask back. */
export const soft = (t) => SOFT.some((r) => r.test(straight(t)));

const FULL = /\b(almost|nearly|practically|already) (full|gone|sold out|booked out)\b|\b(filling|selling|booking) (up|out|fast|quickly)\b|\b(fill|fills|sell|sells|go|goes|going) (up |out )?(fast|quickly|quick)\b|\bfully booked\b|\b(few|handful of|couple of|last)( \w+)? (spots?|places?|slots?|seats?|reformers?)\b/i;
const MONTHS = /\b(January|February|March|April|June|July|August|September|October|November|December)\b/g;
/** Urgency the app did not give it: how full classes are, a month that is not open, a deadline without an offer. */
export function untrue(t, offer = null, facts = null) {
  const s = straight(t);
  return FULL.test(s) || (s.match(MONTHS) ?? []).some((m) => m !== facts?.month)
    || (!offer && /\blast (chance|call)\b|\blimited time\b/i.test(s))
    || (!facts?.places && /\blimited (spots?|places?|slots?|seats?)\b/i.test(s));
}

const bare = (t) => straight(t).replace(/[^\p{L}\p{N}'\s]/gu, " ").replace(/\s+/g, " ").trim().toLowerCase();
/** How often a text signs off in the studio's way: "See you at the reformer" or its name on a line of its own. */
export function signOffs(t, lines) {
  const [bye, name] = lines.map(bare), all = bare(t);
  const byes = new RegExp(`${bye.replace(/^see you (at|on) the reformer$/, "see you (at|on) the reformer")}`, "g");
  return Math.max((all.match(byes) ?? []).length, String(t ?? "").split("\n").filter((l) => bare(l) === name).length);
}

/** The Studio voice text, without the sentences that ask for what is not written any more. */
export const cleanVoice = (v) =>
  String(v ?? "").split(/\r?\n/).map((l) => l.split(/(?<=[.!?])\s+/)
    .filter((s) => !soft(s) && !/pressur|\bsay no\b|\bsign(ing)? off\b/i.test(s)).join(" ").trim()).filter(Boolean).join("\n");

/** The true facts, as the AI is told them. The figure is a marker, so the app writes it. */
export function factLines(facts, mark = true) {
  return [
    facts?.places ? `Every class has only ${mark ? "[places]" : facts.places}.${mark ? " Write [places] and the app puts the number and the word in." : ""}` : null,
    facts?.month ? `Booking for ${facts.month} is open now.` : null,
  ].filter(Boolean);
}
/** The same facts in the app's own words. */
export function hurry(facts) {
  if (facts?.places && facts?.month) return `There are only ${facts.places} in every class, and ${facts.month} is already open for booking.`;
  if (facts?.places) return `There are only ${facts.places} in every class, so book early to get the time you want.`;
  return facts?.month ? `${facts.month} is already open for booking, so you can lock in your favourite times now.` : null;
}
