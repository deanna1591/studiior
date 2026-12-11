// Step 62b: the guard on a configured embed file. On 11 Dec 2026 an embed was
// generated with the local stack's address and key and pasted into the live
// website, which then showed the fallback line. A configured copy is written
// only with the hosted project's URL and its publishable key. Pure; no network.

/** The hosted project URL for a project ref. */
export function hostedProjectUrl(ref) {
  return "https://" + String(ref ?? "").trim() + ".supabase.co";
}

function isLocalOrPrivate(host) {
  const h = String(host).toLowerCase().replace(/^\[|\]$/g, "");
  if (h === "localhost" || h === "::1" || h === "0.0.0.0") return true;
  if (h.endsWith(".localhost") || h.endsWith(".local") || h.endsWith(".test") || h.endsWith(".internal")) return true;
  const m = h.match(/^(\d+)\.(\d+)\.(\d+)\.(\d+)$/);
  if (m) {
    const a = Number(m[1]), b = Number(m[2]);
    if (a === 127 || a === 10 || a === 0) return true;
    if (a === 192 && b === 168) return true;
    if (a === 172 && b >= 16 && b <= 31) return true;
    if (a === 169 && b === 254) return true;
    return true; // any bare IP address is not the hosted project
  }
  if (/^f[cd][0-9a-f]{2}:/.test(h) || h.startsWith("fe80:")) return true;
  return false;
}

/**
 * Why a URL can never go into an embed, whatever the hosted project is: null
 * when it could. Checked before anything is looked up.
 */
export function embedUrlRefusal(url) {
  let u;
  try { u = new URL(String(url)); } catch { return "The Supabase URL is not a URL."; }
  if (isLocalOrPrivate(u.hostname)) {
    return "Refused: the Supabase URL points at this computer or a private address (" + u.hostname
      + "). A website visitor cannot reach it. Use the hosted project URL.";
  }
  if (u.protocol !== "https:") return "Refused: the Supabase URL must be https.";
  return null;
}

/**
 * Why this URL and key may not be written into an embed file: null when they
 * are exactly the hosted project's URL and publishable key. The message never
 * carries a key.
 */
export function embedConfigRefusal(given, hosted) {
  const early = embedUrlRefusal(given?.url);
  if (early) return early;
  if (!hosted?.url || !hosted?.key) return "Refused: the hosted project URL and publishable key could not be read.";
  const trim = (s) => String(s).replace(/\/+$/, "");
  if (trim(given.url) !== trim(hosted.url)) {
    return "Refused: the Supabase URL is not the hosted project URL (" + new URL(hosted.url).hostname + ").";
  }
  if (!String(given?.key ?? "").startsWith("sb_publishable_")) {
    return "Refused: the key is not a publishable key.";
  }
  if (given.key !== hosted.key) {
    return "Refused: the key is not the hosted project's publishable key.";
  }
  return null;
}
