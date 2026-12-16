// Decision 149 (3): the "Do it now" drafts. Pure, so a node test pins the rules.
// The AI writes the sentences; this puts them together, so the subject, the
// paragraphs and the sign-off are always the studio's. It refuses a typed figure
// and falls back to the written draft. Nothing here sends anything.

/** The only emojis a draft may hold. */
export const EMOJIS = ["🎀", "💪🏻", "✨", "🔥", "💗"];
export const PUSH_TITLE_MAX = 50, PUSH_BODY_MAX = 150;

/** How a studio ends a member email: two lines with a blank line between. */
const SIGN_OFF = { reformcollective: ["See you at the reformer!🎀", "RPC Studio"] };
export const signOff = (studio) => SIGN_OFF[studio.slug] ?? ["See you soon!", studio.name];
const says = (studio) => signOff(studio)[1];

const WHO = {
  everyone: "members who said yes to news",
  free_only: "people who came for a free class and have not bought anything yet",
  lapsed: "people who used to come and have stopped",
  never_booked: "people who signed up and never booked a class",
  unfinished_checkout: "people who started to buy and did not finish",
  expiring: "members whose plan ends soon",
  expired: "people whose plan has ended",
};
/** The campaign filter for an audience, as the Campaigns editor keeps it. */
export function audienceFilter(a) {
  if (["lapsed", "never_booked", "unfinished_checkout"].includes(a)) return { situation: a };
  if (["free_only", "expiring", "expired"].includes(a)) return { plan_state: a };
  return {};
}

const obj = (properties) => ({ type: "object", additionalProperties: false, required: Object.keys(properties), properties });
const str = { type: "string" };
const SCHEMA = {
  email: obj({ subject: str, paragraphs: { type: "array", items: str }, button: { type: "string", enum: ["book", "plans"] }, button_label: str }),
  push: obj({ title: str, body: str, link: { type: "string", enum: ["home", "book", "buy"] } }),
  post: obj({ caption: str }),
};
const ASK = {
  email: `Write a short email to these people.
- subject: the words after the person's first name and a comma, which the app adds itself. Start with a small letter unless it is a name. Under 8 words.
- paragraphs: two to four short paragraphs, under 90 words in all. No greeting and no sign-off: the app adds both.
- button: book if the next step is booking a class, plans if it is choosing a plan. button_label: two to four words.`,
  push: `Write one phone push to members.
- title: under ${PUSH_TITLE_MAX - 8} characters. body: one sentence, under ${PUSH_BODY_MAX - 20} characters.
- link: where the tap goes: book for classes, buy for plans, home otherwise.`,
  post: `Write one Instagram caption to go with a picture of this week's timetable. Two to four short lines, ending with how to book: the link in bio. At most three hashtags, on the last line.`,
};

/** The request for one draft. It holds the action and the studio, never a person. */
export function draftRequest(kind, action, studio) {
  const system = `You write for ${says(studio)}, a small boutique fitness studio, in its own voice: warm, plain and personal, never pushy.

Rules:
- Never write a number, a price, a percent, a date or a time, in digits or in words. Prices change, and the app shows them.
- Promise nothing that is not below: no discount, no gift, no free class, no deadline.
- Do not tell people what the studio knows or counts about them.
- No em dashes. ${kind === "push" ? "No emojis" : `At most two emojis, only from ${EMOJIS.join(" ")}`}.
- English, first person plural.

Answer with the JSON only.`;
  const user = [
    studio.voice?.trim() ? `How the studio speaks:\n${studio.voice.trim().slice(0, 1500)}` : null,
    studio.classes?.length ? `Its classes: ${studio.classes.slice(0, 12).join(", ")}.` : null,
    kind === "post" ? null : `Who reads it: ${WHO[action.do_it?.audience] ?? WHO.everyone}.`,
    `What the owner wants to do: ${plain(action.title)}.`,
    ASK[kind],
  ].filter(Boolean).join("\n\n");
  return { system, messages: [{ role: "user", content: user }], output_config: { format: { type: "json_schema", schema: SCHEMA[kind] } } };
}
// The action's own figures are for the owner, so they do not travel.
const plain = (t) => String(t ?? "").replace(/[^\s]*\d[^\s]*/g, "").replace(/\s{2,}/g, " ").trim();

const PICTO = /\p{Extended_Pictographic}(?:\p{Emoji_Modifier}|️|‍\p{Extended_Pictographic})*/gu;
/** House style: no em dashes, only the studio's emojis, at most `max` of them. */
export function tidy(t, max = 2) {
  let n = 0;
  return String(t ?? "").replace(/\s*[—–]\s*/g, ", ").replace(/\{[^}]*\}/g, "")
    .replace(PICTO, (e) => (EMOJIS.includes(e) && n++ < max ? e : "")).replace(/[ \t]{2,}/g, " ").replace(/[ \t]+\n/g, "\n").trim();
}
const NUMBER_WORD = /\b(percent|per cent|pesos?|hundreds?|thousands?|discount|free class|eleven|twelve|fifteen|twenty|thirty|forty|fifty)\b/i;
/** A typed figure, or an offer nobody made. */
export const typed = (t) => /[0-9₱$€£%]/.test(t) || NUMBER_WORD.test(t);

const CLOSING = /^(see you|love|warmly|with love|thank you|thanks|best|xo)\b.{0,40}$/i;

/** The AI's answer as a draft, or null when it breaks a rule. */
export function readDraft(kind, text, studio) {
  let o;
  try { const s = String(text ?? ""); o = JSON.parse(s.slice(s.indexOf("{"), s.lastIndexOf("}") + 1)); } catch { return null; }
  if (kind === "email") {
    if (!Array.isArray(o.paragraphs)) return null;
    const subject = tidy(o.subject, 1).replace(/[.]$/, "").replace(/^[,\s]+/, "");
    let paras = o.paragraphs.map((p) => tidy(p, 2)).filter(Boolean);
    if (paras.length && /^(hi|hello|hey|dear)\b.{0,20}$/i.test(paras[0])) paras = paras.slice(1);
    while (paras.length > 1 && (CLOSING.test(paras[paras.length - 1]) || paras[paras.length - 1] === says(studio))) paras.pop();
    const label = tidy(o.button_label, 0);
    if (!subject || !paras.length || [subject, label, ...paras].some((p) => typed(p) || /https?:|\]\(/.test(p))) return null;
    return emailDraft(subject, paras, o.button === "plans" ? "plans" : "book", label || "Book a class", studio);
  }
  if (kind === "push") {
    const title = tidy(o.title, 0), body = tidy(o.body, 0);
    if (!title || !body || title.length > PUSH_TITLE_MAX || body.length > PUSH_BODY_MAX || typed(title) || typed(body)) return null;
    return { title, body, link: ["home", "book", "buy"].includes(o.link) ? o.link : "book" };
  }
  const caption = tidy(o.caption, 3);
  return caption && !typed(caption) && caption.length <= 900 ? { caption } : null;
}

function emailDraft(subject, paras, button, label, studio) {
  return {
    subject: `{first_name}, ${subject}`,
    body: ["Hi {first_name},", ...paras, `[${label}]({${button === "plans" ? "plans_url" : "book_url"}}){button}`, ...signOff(studio)].join("\n\n"),
  };
}

/** The app's own draft: when AI is off, at its cap, or broke a rule. */
export function writtenDraft(kind, action, studio) {
  if (kind === "push") return { title: "Come move with us this week", body: "There is still room in this week's classes. Pick a time that suits you and save your spot.", link: "book" };
  if (kind === "post") return { caption: `This week's classes are open ✨\nPick the one that fits your day and come move with us.\nBook through the link in our bio.\n#${says(studio).replace(/[^A-Za-z0-9]/g, "").toLowerCase()}` };
  const a = action.do_it?.audience;
  const [subject, paras, button, label] =
    a === "free_only" ? ["ready for your next class?", ["It was lovely having you in class with us.", "If it felt good, the next one feels even better. Have a look at our plans and pick the one that fits your week."], "plans", "See the plans"]
    : a === "lapsed" || a === "expired" ? ["we miss you", ["It has been a while since we saw you in class.", "There is a spot here whenever you are ready. Come back at your own pace, and we will take care of the rest."], "book", "Book a class"]
    : a === "never_booked" ? ["your first class is waiting", ["You signed up with us but have not picked a class yet.", "Choose a time that suits you and come meet us. No experience needed."], "book", "Pick a class"]
    : a === "unfinished_checkout" ? ["still thinking about it?", ["You were looking at our plans and did not finish.", "They are right where you left them, whenever you are ready."], "plans", "See the plans"]
    : a === "expiring" ? ["your plan ends soon", ["It has been so good having you in class.", "Have a look at what would suit you next, so you can keep your rhythm."], "plans", "See the plans"]
    : ["come move with us this week", ["There is still room in this week's classes.", "Pick a time that suits you and come as you are."], "book", "Book a class"];
  return emailDraft(subject, paras, button, label, studio);
}

/** The discount code form, filled in. A short test: one shared code, two weeks, the packs on sale. */
export function codeDraft(today, plans) {
  const end = new Date(Date.parse(`${today}T00:00:00Z`) + 13 * 864e5);
  const month = new Intl.DateTimeFormat("en-GB", { month: "long", timeZone: "UTC" }).format(new Date(`${today}T00:00:00Z`));
  return { code: "MOVE10", name: `${month} test`, pct: 10, max_uses: 30, starts_on: today, ends_on: end.toISOString().slice(0, 10),
           plan_ids: plans.filter((p) => p.type === "class_pack" && !p.private_pack && p.visibility === "public").map((p) => p.id) };
}

/** The staff pages a step may name. */
export const PAGES = {
  growth: ["/retention#growth", "Which classes earn"], retention: ["/retention", "Retention"], campaigns: ["/campaigns", "Campaigns"],
  push: ["/campaigns/push", "Push"], codes: ["/settings/promotions/codes", "Discount codes"], promotions: ["/settings/promotions", "Promotions"],
  schedule: ["/schedule", "Schedule"], posts: ["/settings/marketing/schedule-posts", "Schedule posts"], plans: ["/plans", "Plans"], members: ["/members", "Members"],
};
export const pageFor = (p) => PAGES[p] ?? ["/retention", "Retention"];
export const BUTTON = { email: "Write the email", push: "Write the push", code: "Fill in the code", post: "Write the caption", page: "Open the page" };
export const EFFORT = { "5m": "5 minutes", "30m": "30 minutes", build: "Needs a build" };
export const KIND = { timetable: "Timetable", conversion: "New members", retention: "Keeping members", promo: "Promotion", pricing: "Pricing", coach: "Coaches" };

/** "₱500 to ₱1,200 a month". */
export const gainText = (low, high, money) =>
  high == null ? null : low === high ? `about ${money(high)} a month` : `${money(low)} to ${money(high)} a month`;

/** How far the list goes towards break-even (point 7). */
export function breakEven(p, money) {
  if (!p) return null;
  const now = p.base_cents < 0 ? `a loss of ${money(-p.base_cents)} a month` : `a profit of ${money(p.base_cents)} a month`;
  if (!p.high_cents) return `The studio is at ${now}. None of this week's actions has a figure yet, so they are ideas to test.`;
  const g = gainText(p.low_cents, p.high_cents, money).replace(" a month", "");
  if (p.base_cents >= 0) return `The studio is at ${now}. The actions with a figure would add ${g}.`;
  const gap = p.base_cents + p.high_cents;
  return `The studio is at ${now}. The actions with a figure would add ${g}${gap < 0 ? `, so at best ${money(-gap)} a month is still missing to break even` : ", which at best covers the loss"}.`;
}

/** One line for a finished action. */
export function resultLine(d, money, day) {
  const said = gainText(d.low_cents, d.high_cents, money);
  const predicted = said ? `Predicted ${said}.` : "No figure was predicted.";
  if (d.result) {
    if (!d.result.enough) return `${predicted} Too few to tell yet.`;
    const c = d.result.change_cents;
    return `${predicted} Changed by ${c < 0 ? "−" : "+"}${money(Math.abs(c))} a month, ${day(d.result.from)} to ${day(d.result.to)} against the 4 weeks before.`;
  }
  return d.check_on ? `${predicted} Checked on ${day(d.check_on)}.` : `${predicted} Not measured.`;
}
