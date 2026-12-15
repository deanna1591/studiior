// Decision 134 (n): the ONE definition of a creator's link, as amended: any
// http or https web link. Only an empty field or text with no link is refused.
//
// Every pattern below is written so JavaScript and PostgreSQL read it the same
// way, and creator_link_clean(text) in the database carries these exact strings:
// test/creator-link.test.mjs fails when the migration and this file differ, and
// runs the same links (test/creator_links_test.sql) through both.
//
// A link is judged by its shape alone. Nothing is fetched.

/** Invisible characters a copied link can carry; removed before reading. */
export const LINK_INVISIBLE = "\\u200B-\\u200F\\u202A-\\u202E\\u2060\\uFEFF";
/** A web link with its scheme, and one pasted without it ("instagram.com/..."). */
export const LINK_WEB = "^https?://[^\\s/?#@:<>\"]+\\.[^\\s/?#@:<>\"]+(:[0-9]+)?([/?#].*)?$";
export const LINK_BARE = "^([A-Za-z0-9-]+\\.)+[A-Za-z]{2,}/";
/** Punctuation stuck in front of a link, and after it. */
export const LINK_LEAD = "^[^A-Za-z0-9]+";
export const LINK_TAIL = "[^A-Za-z0-9/_=&%#?+~*$@-]+$";
/** The same, for a link that has a bracket inside it and may end in one. */
export const LINK_TAIL_BRACKET = "[^A-Za-z0-9/_=&%#?+~*$@)-]+$";

const re = (s, flags = "i") => new RegExp(s, flags);

/**
 * The first web link in what the creator pasted, trimmed of spaces and any text
 * around it; null when there is none. The same steps as creator_link_clean.
 */
export function creatorLinkClean(text) {
  const words = String(text ?? "")
    .replace(re(`[${LINK_INVISIBLE}]`, "g"), "").replace(/ /g, " ").trim().split(/\s+/);
  for (const w of words) {
    const bare = w.replace(re(LINK_LEAD), "");
    const at = w.search(/https?:\/\//i);
    // "Link:https://..." drops the word in front.
    const found = re(LINK_BARE).test(bare) ? bare : at >= 0 ? w.slice(at) : null;
    if (found == null) continue;
    const link = found.replace(re(found.includes("(") ? LINK_TAIL_BRACKET : LINK_TAIL), "");
    if (re(LINK_BARE).test(link) || re(LINK_WEB).test(link)) return link;
  }
  return null;
}

export function creatorLinkOk(text) {
  return creatorLinkClean(text) != null;
}

/** The refusal, naming the field: kind is "reel" or "feed_post". */
export function badLinkLine(kind) {
  return `Your ${kind === "feed_post" ? "feed post" : "Reel"} link doesn't look right. `
    + "Paste the link from Share > Copy link, for example instagram.com/reel/ABC123.";
}

/** First path words on instagram.com that are not a person's profile. */
const NOT_A_PROFILE = new Set(["reel", "reels", "p", "tv", "share", "stories", "explore", "accounts", "direct", "s"]);

/** A link to somebody's profile rather than to a post. Only ever a hint. */
export function looksLikeProfile(text) {
  const link = creatorLinkClean(text);
  if (!link) return false;
  if (/^(https?:\/\/)?((www|m)\.)?tiktok\.com\/@[^/?#]+\/?([?#].*)?$/i.test(link)) return true;
  const ig = link.match(/^(?:https?:\/\/)?(?:(?:www|m)\.)?instagram\.com\/([A-Za-z0-9_.]+)(?:\/(?:reels|tagged))?\/?(?:[?#].*)?$/i);
  return !!ig && !NOT_A_PROFILE.has(ig[1].toLowerCase());
}

export const PROFILE_HINT = "This looks like your profile. A link to the post helps us find it faster.";
export const STAFF_PROFILE_HINT = "This looks like their profile. A link to the post helps us find it faster.";
