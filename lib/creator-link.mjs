// Decision 134 (n): the ONE definition of a creator's post link.
//
// Every pattern below is written so JavaScript and PostgreSQL read it the same
// way, and creator_link_clean(text) in the database carries these exact strings:
// test/creator-link.test.mjs fails when the migration and this file differ, and
// runs the same links (test/creator_links_test.sql) through both.
//
// A link is judged by its shape alone. Nothing is fetched.

/** Invisible characters a copied link can carry; removed before reading. */
export const LINK_INVISIBLE = "\\u200B-\\u200F\\u202A-\\u202E\\u2060\\uFEFF";
/** A word that reads as a web address: it has a scheme, or a host and a slash. */
export const LINK_LIKE = "^(https?://|[A-Za-z0-9.-]+\\.[A-Za-z]{2,}/)";
/** Punctuation stuck in front of a link, and after it. */
export const LINK_LEAD = "^[^A-Za-z0-9]+";
export const LINK_TAIL = "[^A-Za-z0-9/_=&%#?+~*$@-]+$";
/** Two addresses run together in one word. */
export const LINK_TWO = "(https?://.*https?://|(instagram|tiktok)\\.com/.*(instagram|tiktok)\\.com/)";

export const CREATOR_LINK_PARTS = [
  // /reel/, /reels/, /p/ and /tv/, with or without a username (or "share") first.
  "((www|m)\\.)?instagram\\.com/([A-Za-z0-9_.]+/)?(reels?|p|tv)/[A-Za-z0-9_-]+",
  // instagram.com/share/{code}
  "((www|m)\\.)?instagram\\.com/share/[A-Za-z0-9_-]{6,}",
  "((www|m)\\.)?tiktok\\.com/@[A-Za-z0-9_.]+/(video|photo)/[0-9]+",
  "(vm|vt)\\.tiktok\\.com/[A-Za-z0-9]+",
  "((www|m)\\.)?tiktok\\.com/t/[A-Za-z0-9]+",
];
export const CREATOR_LINK = `^(https?://)?(${CREATOR_LINK_PARTS.join("|")})/?([?#].*)?$`;

const re = (s, flags = "i") => new RegExp(s, flags);

/**
 * The one post link in what the creator pasted, trimmed of spaces and any text
 * around it; null when there is none, more than one, or it is not a single
 * Instagram or TikTok post. The same steps as creator_link_clean.
 */
export function creatorLinkClean(text) {
  const words = String(text ?? "")
    .replace(re(`[${LINK_INVISIBLE}]`, "g"), "").replace(/\u00A0/g, " ").trim().split(/\s+/);
  const links = [];
  for (const w of words) {
    const at = w.search(/https?:\/\//i);
    // "Link:https://..." drops the word in front; an address in front is a second link.
    if (at > 0 && w.slice(0, at).includes("/")) return null;
    const u = at >= 0 ? w.slice(at) : w.replace(re(LINK_LEAD), "");
    if (re(LINK_LIKE).test(u)) links.push(u.replace(re(LINK_TAIL), ""));
  }
  if (links.length !== 1) return null;
  const [link] = links;
  return !re(LINK_TWO).test(link) && re(CREATOR_LINK).test(link) ? link : null;
}

export function creatorLinkOk(text) {
  return creatorLinkClean(text) != null;
}

/** The refusal, naming the field: kind is "reel" or "feed_post". */
export function badLinkLine(kind) {
  return `Your ${kind === "feed_post" ? "feed post" : "Reel"} link doesn't look right. `
    + "Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.";
}
