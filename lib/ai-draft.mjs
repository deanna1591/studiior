// Decision 79b — the AI-draft prompt and the STRICT parse of the model's reply.
// Pure: no network, so a node test can pin the prompt and the parse with fixtures.

import { STYLE, cleanVoice, factLines, signOffs, soft, untrue } from "./draft-style.mjs";

const SITUATION_HINT = {
  unconverted: "They took a free class and have not bought yet — show them what the next class gives them and get them to choose a plan now.",
  at_risk: "They were a regular and have slipped — make them want that after-class feeling back and book now.",
  drifting: "They have gone a little quiet — make them excited to book their next class now.",
  expiring: "Their plan is ending soon — get them to choose the next plan now and keep their times.",
  lapsed: "Their plan ended a while ago — make coming back feel exciting and worth doing now.",
};

const MONTH = /^(January|February|March|April|June|July|August|September|October|November|December)$/;
const SIGN = "Keep the sign-off as it stands in the current text, once, at the end, and never repeat it.";
const spoken = (voice) => { const v = cleanVoice(voice); return v ? `How this studio speaks:\n${v}\n\n` : ""; };

/** Decision 149 (b): the same checks as the Do it now drafts, for text whose sign-off stands in it already. */
export const followsStyle = (draft, signOff, facts = null, given = "") => {
  // A month the app gave with the member's own dates is not a claim.
  const all = `${draft.subject}\n${draft.body}`.replace(/\b[A-Z][a-z]{2,8}\b/g, (w) => (new RegExp(`\\b${w.slice(0, 3)}`).test(given) && MONTH.test(w) ? " " : w));
  return !soft(all) && !untrue(all, null, facts) && signOffs(draft.body, signOff) < 2;
};

/** The system + user messages for the Anthropic Messages API. */
export function buildPrompt(ctx, voice, currentSubject, currentBody, situation, hurry = null) {
  const c = ctx ?? {};
  const facts = [
    `Member first name: ${c.first_name ?? "there"}`,
    `Studio: ${c.studio_name ?? ""}`,
    c.last_class ? `Last class: ${c.last_class}${c.last_class_date ? ` on ${c.last_class_date}` : ""}${c.instructor_first ? ` with ${c.instructor_first}` : ""}` : null,
    c.days_since ? `Days since last visit: ${c.days_since}` : null,
    c.plan_name ? `Plan: ${c.plan_name}` : null,
    c.expires_on ? `Plan ends: ${c.expires_on}` : null,
    c.offer_plan_name ? `Offer: ${c.offer_plan_name}` : null,
    ...factLines(hurry, false),
  ].filter(Boolean).join("\n");

  const system =
    "You write a short retention email for a boutique fitness studio to one member. " +
    "Keep it to 120 words or fewer. Write in the first person plural, as the studio. " +
    "Write in English. Promise NOTHING that is not in the facts: no discounts, no prices, no dates that were not supplied, no classes that were not named, no booking link or offer you were not given. " +
    'Reply with ONLY a JSON object: {"subject": "...", "body": "..."}. ' +
    "The body is plain text where a blank line is a new paragraph, **bold** marks emphasis, and [text](https://url) is a link. No other keys, no commentary. " +
    SIGN + "\n\n" + STYLE;

  const user =
    spoken(voice) +
    `Situation: ${SITUATION_HINT[situation] ?? "A friendly retention note."}\n\n` +
    `Facts (do not go beyond these):\n${facts}\n\n` +
    `The studio's current draft, to rewrite in their voice:\nSubject: ${currentSubject ?? ""}\n\n${currentBody ?? ""}`;

  return { system, user };
}

/** The bulk variant: one body for many members, so the model keeps {placeholders}
 *  (it does not know any one member), rewriting only the voice. */
export function buildBulkPrompt(voice, currentSubject, currentBody, situation, hurry = null) {
  const system =
    "You rewrite a retention email TEMPLATE for a boutique fitness studio in the studio's own voice. " +
    "This one email goes to many members, so keep EVERY {placeholder} token (like {first_name}, {last_class}, {book_url}) exactly as written — do not fill them in, do not remove them, do not add new ones. " +
    "Keep it to 120 words or fewer, first person plural as the studio, English. Promise nothing not already in the template: no discounts, no prices, no new links. " +
    'Reply with ONLY a JSON object: {"subject": "...", "body": "..."} — the body in plain text with blank-line paragraphs, **bold**, and [text](url). No commentary. ' +
    SIGN + "\n\n" + STYLE;
  const facts = factLines(hurry, false);
  const user =
    spoken(voice) +
    `Situation: ${SITUATION_HINT[situation] ?? "A friendly retention note."}\n\n` +
    (facts.length ? `True facts you may use:\n${facts.join("\n")}\n\n` : "") +
    `The template to rewrite (keep the {placeholders}):\nSubject: ${currentSubject ?? ""}\n\n${currentBody ?? ""}`;
  return { system, user };
}

/** STRICT: only a JSON object with a non-empty string subject AND body passes. */
export function parseDraft(text) {
  if (typeof text !== "string") return null;
  let raw = text.trim();
  const fence = raw.match(/^```(?:json)?\s*([\s\S]*?)\s*```$/);
  if (fence) raw = fence[1].trim();
  const start = raw.indexOf("{"); const end = raw.lastIndexOf("}");
  if (start < 0 || end <= start) return null;
  let obj;
  try { obj = JSON.parse(raw.slice(start, end + 1)); } catch { return null; }
  if (!obj || typeof obj !== "object" || Array.isArray(obj)) return null;
  const { subject, body } = obj;
  if (typeof subject !== "string" || typeof body !== "string") return null;
  if (!subject.trim() || !body.trim()) return null;
  return { subject: subject.trim(), body: body.trim() };
}

/** The text and token usage out of an Anthropic Messages API response. */
export function parseApiResponse(json) {
  const text = Array.isArray(json?.content)
    ? json.content.filter((b) => b && b.type === "text").map((b) => b.text).join("")
    : "";
  return {
    text,
    inputTokens: json?.usage?.input_tokens ?? null,
    outputTokens: json?.usage?.output_tokens ?? null,
  };
}
