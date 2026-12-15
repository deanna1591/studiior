// Decision 77 — THE one renderer for a composed email body. Pure, no imports, so
// `node --test` runs it (test/email-body.test.mjs) and the Next preview + the
// campaign/closure/retention senders all parse the markup in exactly one place.
//
// Decision 80a grows the markup by four blocks (a button, a card, a quote, a
// divider) on top of the original paragraphs / **bold** / links / images:
//   - a blank line separates blocks;
//   - **bold** → <strong>;
//   - [text](https://url) → a link, http/https only (else the literal text);
//   - ![alt](url) ALONE on a line → a full-width <img alt="…">;
//   - [Label](https://url){button} ALONE in a block → a bulletproof (table)
//     button in the accent colour;
//   - a block of `::: card` … `:::` with name/detail/price/button lines → a
//     bordered single-column card. An optional `style: accent` line (Decision
//     80e) fills the card with the studio accent, sets the text white and
//     inverts the button to white-on-accent; a bad value is ignored (plain
//     card). `::: plan <id>` / `::: class <id>` resolve
//     to those lines through a caller-supplied resolver (opts.resolve);
//   - a block whose every line starts with `> ` → an indented quote, with a
//     trailing ` — Name` shown as the attribution;
//   - a block that is exactly `---` → a 1px rule;
//   - everything else is HTML-escaped. No headings, colours, raw HTML.
//
// renderBody(text, opts?) → { html, text }. The one-arg call is unchanged, so
// every existing body renders identically (test/email-body.test.mjs). opts:
//   - accent: the button/card button background. A real "#rrggbb" is paired with
//     a readable text colour here; the literal token "{accent}" (used by the
//     SQL-rendered system templates, which are static and filled per-studio by
//     render_notification) emits "{accent}" / "{accent_on}" for SQL to fill.
//   - resolve(kind, id) → { name, detail?, price?, button?: {label,url} } | null,
//     for the ::: plan / ::: class shorthands (Next supplies it from the DB).
//
// All block HTML is table-based and inline-styled — no CSS classes — so it
// survives Gmail, Apple Mail and Outlook.

const EMAIL_FONT = "-apple-system,BlinkMacSystemFont,'Segoe UI',Helvetica,Arial,sans-serif";
const NEUTRAL_ACCENT = "#78716C";
const INK = "#14170E";
const MUTED = "#57534E";
const LINE = "#E7E5E4";

/** Escape the five HTML-significant characters. */
function esc(s) {
  return String(s)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

/** http(s) only; everything else is not a link we will emit. */
function isSafeUrl(url) {
  return /^https?:\/\/[^\s)]+$/i.test(url);
}

/**
 * A button/card destination may ALSO be a bare `{placeholder}` token — the
 * SQL-rendered system templates author their buttons with {buy_url}/{manage_link}
 * and render_notification fills them. Harmless in a composed body (a literal
 * {token} is a dead link, escaped, never an injection). Housekeeping (task 8):
 * inline [text](url) links take the same rule, so [Manage this booking]({manage_link})
 * renders as an anchor with the token kept in the href for substitution to fill;
 * a non-token, non-http url still falls through to literal text.
 */
function isButtonUrl(url) {
  const u = String(url).trim();
  return isSafeUrl(u) || /^\{[a-zA-Z_]+\}$/.test(u);
}

/**
 * A readable text colour on an accent fill. A real hex is paired here by
 * brightness (YIQ, the well-known approximation) so a pale accent (lime) gets
 * dark ink and a dark one gets white; the "{accent}" token — the SQL templates'
 * static case — hands the pairing to render_notification's `{accent_on}`.
 */
function onAccent(accent) {
  const m = /^#?([0-9a-f]{6})$/i.exec(String(accent).trim());
  if (!m) return "{accent_on}";
  const n = parseInt(m[1], 16);
  const r = (n >> 16) & 255, g = (n >> 8) & 255, b = n & 255;
  return (r * 299 + g * 587 + b * 114) / 1000 >= 150 ? INK : "#FFFFFF";
}

// Decision 112 (b): an image line, optionally wrapped in a link. The image URL
// may itself contain brackets (a Webflow file "ticket (1).png"), so the plain
// form takes everything up to the LAST ")" and the wrapped form up to ")](".
const IMG_LINE = /^!\[([^\]]*)\]\((.+)\)$/;                       // ![alt](url)
const IMG_LINK_LINE = /^\[!\[([^\]]*)\]\((.+?)\)\]\((.+)\)$/;    // [![alt](url)](target)
const BUTTON_LINE = /^\[([^\]]+)\]\(([^)]+)\)\{button\}$/; // [Label](url){button} alone
const LINK = /\[([^\]]+)\]\(([^)]+)\)/g;             // [text](url)
const BOLD = /\*\*([^*]+)\*\*/g;                     // **bold**
const SHORTHAND = /^:::\s+(plan|class)\s+(.+)$/;     // ::: plan <id>

/**
 * Inline markup for one run of text (already split on image lines). Escapes
 * first, then re-introduces ONLY the markup we allow, on the escaped string, so
 * a `<script>` in the body can never become a tag. Links whose URL is not
 * http(s) are emitted as their literal text (escaped), never as an anchor.
 */
function inlineHtml(run) {
  let out = "";
  let last = 0;
  let m;
  LINK.lastIndex = 0;
  while ((m = LINK.exec(run)) !== null) {
    out += boldHtml(esc(run.slice(last, m.index)));
    const [whole, label, url] = m;
    if (isButtonUrl(url.trim())) {
      out += `<a href="${esc(url.trim())}">${boldHtml(esc(label))}</a>`;
    } else {
      out += boldHtml(esc(whole));
    }
    last = m.index + whole.length;
  }
  out += boldHtml(esc(run.slice(last)));
  return out;
}

/**
 * Decision 112 (b): an image or link-target URL made email safe. Spaces and
 * brackets are percent-encoded; a quote, angle bracket, backtick, backslash or
 * any other whitespace makes it unusable (null). The image itself must be https.
 */
export function cleanEmailUrl(url) {
  const u = String(url ?? "").trim().replace(/ /g, "%20").replace(/\(/g, "%28").replace(/\)/g, "%29");
  if (/["'<>`\\\s]/.test(u)) return null;
  return u;
}
function imageSrc(url) {
  const u = cleanEmailUrl(url);
  return u && /^https:\/\/[^/]+\.[^/]+/i.test(u) ? u : null;
}
function imageTarget(url) {
  const raw = String(url ?? "").trim();
  if (/^\{[a-zA-Z_]+\}$/.test(raw)) return raw;
  const u = cleanEmailUrl(raw);
  return u && /^https:\/\/[^/]+\.[^/]+/i.test(u) ? u : null;
}
/** Centred, up to 560 px, rounded like the frame's buttons, inline styles only. */
function imageHtml(alt, src, target) {
  const img = `<img src="${esc(src)}" alt="${esc(alt)}" width="560" border="0" style="display:block;width:100%;max-width:560px;height:auto;border:0;outline:none;text-decoration:none;border-radius:12px;margin:0 auto;" />`;
  const inner = target ? `<a href="${esc(target)}" target="_blank" style="display:block;text-decoration:none;border:0;">${img}</a>` : img;
  return `<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0;border-collapse:collapse;"><tr><td align="center" style="padding:0;">${inner}</td></tr></table>`;
}

/**
 * Decision 112 (b): what the composer warns about. Each line that looks like an
 * image line but will not render as one gets a sentence; [] when all is well.
 */
export function imageLineProblems(input) {
  const out = [];
  for (const raw of String(input ?? "").replace(/\r\n/g, "\n").split("\n")) {
    const line = raw.trim();
    if (!/^\[?!\[/.test(line)) continue;
    const w = IMG_LINK_LINE.exec(line);
    const m = w ? null : IMG_LINE.exec(line);
    if (!w && !m) { out.push("An image line must read ![alt text](https://...) on its own line."); continue; }
    const src = w ? w[2] : m[2];
    if (cleanEmailUrl(src) === null) out.push("That image link has characters an email cannot use. Copy the link again from the image's page.");
    else if (!imageSrc(src)) out.push("An image link must start with https://.");
    else if (w && !imageTarget(w[3])) out.push("The link around an image must start with https:// or be a link such as {book_url}.");
  }
  return out;
}

/** **bold** on an ALREADY-ESCAPED string (no HTML can be introduced by it). */
function boldHtml(escaped) {
  return escaped.replace(BOLD, "<strong>$1</strong>");
}

/** Strip the inline markup for the plain-text output (links → their text). */
function inlineText(run) {
  return run
    .replace(LINK, (whole, label, url) => (isButtonUrl(url.trim()) ? label : whole))
    .replace(BOLD, "$1");
}

/** A bulletproof (table) button. Returns "" for an unsafe URL. */
function buttonHtml(label, url, accent, accentOn) {
  if (!isButtonUrl(url)) return "";
  return (
    `<table role="presentation" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0">` +
    `<tr><td align="center" style="border-radius:6px;background:${accent}">` +
    `<a href="${esc(String(url).trim())}" style="display:inline-block;padding:11px 24px;` +
    `font-family:${EMAIL_FONT};font-size:15px;font-weight:600;line-height:1;` +
    `color:${accentOn};text-decoration:none;border-radius:6px">${esc(label)}</a>` +
    `</td></tr></table>`
  );
}

/**
 * A single-column card from { name, detail, price, button, style }.
 * Default — bordered, ink name/price, muted detail, accent-filled button.
 * style:"accent" (Decision 80e) — the card cell is filled with the accent, the
 * name/detail/price are white (name + price bold, detail regular), and the
 * button is inverted to white-on-accent (white fill, accent-coloured text). In
 * the composer case `accent` is the literal "{accent}" token, so the cell
 * background and the button's text colour emit "{accent}" for render_email to
 * fill per studio; white (#FFFFFF) is a literal and needs no token.
 */
function cardHtml(c, accent, accentOn) {
  const isAccent = c.style === "accent";
  const nameColor = isAccent ? "#FFFFFF" : INK;
  const detailColor = isAccent ? "#FFFFFF" : MUTED;
  const priceColor = isAccent ? "#FFFFFF" : INK;
  const rows = [];
  if (c.name) rows.push(`<div style="font-family:${EMAIL_FONT};font-size:16px;font-weight:600;color:${nameColor}">${esc(c.name)}</div>`);
  if (c.detail) rows.push(`<div style="font-family:${EMAIL_FONT};font-size:14px;line-height:20px;color:${detailColor};margin-top:4px">${esc(c.detail)}</div>`);
  if (c.price) rows.push(`<div style="font-family:${EMAIL_FONT};font-size:15px;font-weight:600;color:${priceColor};margin-top:8px">${esc(c.price)}</div>`);
  if (c.button && c.button.label && isButtonUrl(c.button.url)) {
    const btnBg = isAccent ? "#FFFFFF" : accent;
    const btnText = isAccent ? accent : accentOn;
    rows.push(`<div style="margin-top:4px">${buttonHtml(c.button.label, c.button.url, btnBg, btnText)}</div>`);
  }
  if (rows.length === 0) return "";
  const cell = isAccent
    ? `background:${accent};border-radius:8px;padding:16px`
    : `border:1px solid ${LINE};border-radius:8px;padding:16px`;
  return (
    `<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0">` +
    `<tr><td style="${cell}">` +
    rows.join("") +
    `</td></tr></table>`
  );
}

/** Parse the body of a `::: card` block (name/detail/price/button lines). */
function parseCardLines(lines) {
  const c = {};
  for (const raw of lines) {
    const line = raw.trim();
    const colon = line.indexOf(":");
    if (colon < 0) { c.detail = c.detail ? c.detail + " " + line : line; continue; }
    const k = line.slice(0, colon).trim().toLowerCase();
    const v = line.slice(colon + 1).trim();
    if (k === "name") c.name = v;
    else if (k === "detail") c.detail = v;
    else if (k === "price") c.price = v;
    else if (k === "button") {
      const bar = v.indexOf("|");
      if (bar >= 0) c.button = { label: v.slice(0, bar).trim(), url: v.slice(bar + 1).trim() };
    } else if (k === "style") {
      // Decision 80e: the only recognised value is "accent"; any other value
      // (a bad value) is ignored — the line is dropped and the card is plain.
      if (v.toLowerCase() === "accent") c.style = "accent";
    } else {
      c.detail = c.detail ? c.detail + " " + line : line;
    }
  }
  return c;
}

/** A card's plain-text form. */
function cardText(c) {
  const parts = [];
  if (c.name) parts.push(c.name);
  if (c.detail) parts.push(c.detail);
  if (c.price) parts.push(c.price);
  if (c.button && c.button.label) parts.push(`${c.button.label}: ${c.button.url}`);
  return parts.join("\n");
}

/** An indented quote, with a trailing " — Name" shown as attribution. */
function quoteHtml(lines) {
  let body = lines.map((l) => l.replace(/^>\s?/, "")).join("\n");
  let name = null;
  const m = /\s+[—-]\s+([^\n]+)$/.exec(body);
  if (m) { name = m[1].trim(); body = body.slice(0, m.index); }
  const bodyHtml = body.split("\n").map(inlineHtml).join("<br>");
  const nameHtml = name
    ? `<div style="font-family:${EMAIL_FONT};font-size:13px;color:#78716C;margin-top:6px">— ${esc(name)}</div>`
    : "";
  return (
    `<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:16px 0">` +
    `<tr><td style="border-left:3px solid ${LINE};padding:2px 0 2px 16px">` +
    `<div style="font-family:${EMAIL_FONT};font-size:15px;line-height:22px;font-style:italic;color:#44403C">${bodyHtml}</div>` +
    nameHtml +
    `</td></tr></table>`
  );
}

function quoteText(lines) {
  return lines.map((l) => l.replace(/^>\s?/, "")).join("\n");
}

const DIVIDER_HTML =
  `<table role="presentation" width="100%" cellspacing="0" cellpadding="0" border="0" style="margin:20px 0">` +
  `<tr><td style="border-top:1px solid ${LINE};font-size:1px;line-height:1px;height:1px">&nbsp;</td></tr></table>`;

/**
 * @param {string} input the composed body
 * @param {{accent?: string, resolve?: (kind: string, id: string) => any}} [opts]
 * @returns {{ html: string, text: string }}
 */
export function renderBody(input, opts = {}) {
  const accent = opts.accent || NEUTRAL_ACCENT;
  const accentOn = onAccent(accent);
  const resolve = typeof opts.resolve === "function" ? opts.resolve : null;

  const src = String(input ?? "").replace(/\r\n/g, "\n");
  const blocks = src.split(/\n{2,}/);

  const htmlParts = [];
  const textParts = [];
  for (const raw of blocks) {
    const block = raw.replace(/^\n+|\n+$/g, "");
    if (block === "") continue;
    const trimmed = block.trim();

    // Divider — a block that is exactly ---
    if (trimmed === "---") {
      htmlParts.push(DIVIDER_HTML);
      continue; // no plain-text line for a rule
    }

    // Button — [Label](url){button} alone in a block
    const btn = BUTTON_LINE.exec(trimmed);
    if (btn && isButtonUrl(btn[2])) {
      htmlParts.push(buttonHtml(btn[1], btn[2], accent, accentOn));
      textParts.push(`${btn[1]}: ${btn[2].trim()}`);
      continue;
    }

    // Card — ::: card … :::  or the ::: plan/class <id> shorthand
    if (trimmed.startsWith(":::")) {
      const lines = trimmed.split("\n");
      const short = SHORTHAND.exec(lines[0].trim());
      if (short) {
        const data = resolve ? resolve(short[1], short[2].trim()) : null;
        if (data) {
          const html = cardHtml(data, accent, accentOn);
          if (html) { htmlParts.push(html); textParts.push(cardText(data)); continue; }
        }
        // No resolver / nothing resolved — degrade to the literal text.
        htmlParts.push("<p>" + inlineHtml(trimmed) + "</p>");
        textParts.push(inlineText(trimmed));
        continue;
      }
      if (/^:::\s+card$/.test(lines[0].trim())) {
        const inner = lines.slice(1).filter((l) => l.trim() !== ":::");
        const c = parseCardLines(inner);
        const html = cardHtml(c, accent, accentOn);
        if (html) { htmlParts.push(html); textParts.push(cardText(c)); continue; }
        // An empty card falls through to a paragraph.
      }
    }

    // Quote — every non-empty line begins with >
    const qlines = block.split("\n");
    if (qlines.every((l) => /^>\s?/.test(l))) {
      htmlParts.push(quoteHtml(qlines));
      textParts.push(quoteText(qlines));
      continue;
    }

    // Image — ![alt](https://url) alone on a line, or wrapped in a link
    // [![alt](https://url)](target) so it can be tapped (Decision 112 (b)).
    const wrapped = IMG_LINK_LINE.exec(trimmed);
    if (wrapped) {
      const [, alt, url, to] = wrapped;
      const src = imageSrc(url), target = imageTarget(to);
      if (src && target) {
        htmlParts.push(imageHtml(alt, src, target));
        textParts.push(`${alt || "Image"}: ${target}`);
        continue;
      }
    }
    const img = wrapped ? null : IMG_LINE.exec(trimmed);
    if (img) {
      const [, alt, url] = img;
      const src = imageSrc(url);
      if (src) {
        htmlParts.push(imageHtml(alt, src, null));
        textParts.push(alt || "Image");
        continue;
      }
    }
    // An image line that cannot be used (not https, or an unusable character)
    // is shown as its own plain text, never as an image or a link.
    if (wrapped || img) {
      htmlParts.push("<p>" + esc(trimmed) + "</p>");
      textParts.push(trimmed);
      continue;
    }

    // A paragraph: single newlines inside become <br>.
    const lines = block.split("\n");
    htmlParts.push("<p>" + lines.map(inlineHtml).join("<br>") + "</p>");
    textParts.push(lines.map(inlineText).join("\n"));
  }

  return {
    html: htmlParts.join("\n"),
    text: textParts.join("\n\n"),
  };
}

/**
 * Decision 112 (b) note: a one-off email's payload carries only its
 * unsubscribe link, so {book_url} and {plans_url} are filled from the studio's
 * member app address before the body is rendered (they would otherwise be
 * blanked by render_email). Other text is untouched.
 */
export function fillLinkTokens(input, links) {
  let s = String(input ?? "");
  for (const [k, v] of Object.entries(links ?? {})) {
    if (typeof v === "string" && /^https:\/\//.test(v)) s = s.split(`{${k}}`).join(v);
  }
  return s;
}

/** Decision 112 (b): the "Add image" helper's link choices. */
export const IMAGE_LINK_TO = { none: null, book: "{book_url}", plans: "{plans_url}" };

/**
 * Decision 112 (b): the line the "Add image" helper inserts, or the sentence
 * that says why not. Alt text loses brackets and line breaks so the line parses.
 */
export function imageLine(url, alt, linkTo = "none") {
  const raw = String(url ?? "").trim();
  if (!raw) return { error: "Paste the image link first." };
  const clean = cleanEmailUrl(raw);
  if (clean === null) return { error: "That image link has characters an email cannot use. Copy the link again from the image's page." };
  if (!/^https:\/\/[^/]+\.[^/]+/i.test(clean)) return { error: "An image link must start with https://." };
  const a = String(alt ?? "").replace(/[\[\]\r\n]/g, " ").replace(/\s+/g, " ").trim();
  if (!a) return { error: "Type a few words describing the image, for people who do not load images." };
  const img = `![${a}](${clean})`;
  const to = Object.prototype.hasOwnProperty.call(IMAGE_LINK_TO, linkTo) ? IMAGE_LINK_TO[linkTo] : null;
  return { line: to ? `[${img}](${to})` : img };
}
