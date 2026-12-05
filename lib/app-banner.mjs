// Decision 130: "The app is here". The one rule for the store banner on Home,
// the Settings "Your app" links and the /install store button. Pure, so it is
// unit-tested; the shell check is lib/native-shell.mjs (127 (a)).

export const BANNER_HIDE_DAYS = 30;
const DAY_MS = 24 * 3600 * 1000;

export const BANNER_LINE =
  "By popular demand. Faster booking, your plan at a glance, and a ping when your class is confirmed.";

/** The localStorage key for one studio's banner on this device. */
export function bannerKey(slug) {
  return `studiior.appBanner.${slug || "studio"}`;
}

/**
 * The visitor's platform. iPhone, iPad and iPod are "ios"; an iPad that reports
 * itself as a Mac (iPadOS desktop mode) is told apart by its touch points.
 */
export function platformOf({ userAgent = "", maxTouchPoints = 0 } = {}) {
  const ua = String(userAgent);
  if (/iPhone|iPad|iPod/i.test(ua)) return "ios";
  if (/Macintosh/i.test(ua) && Number(maxTouchPoints) > 1) return "ios";
  if (/Android/i.test(ua)) return "android";
  return "other";
}

const clean = (u) => (typeof u === "string" && u.trim() ? u.trim() : null);

/** True when the studio has either store link. */
export function hasStoreLink({ appStoreUrl, googlePlayUrl } = {}) {
  return !!(clean(appStoreUrl) || clean(googlePlayUrl));
}

/**
 * The store for this platform, or null. iPhone and iPad go to the App Store,
 * Android to Google Play, anything else to the App Store if set, else Google
 * Play. Null when that platform's link is empty.
 */
export function storeFor(platform, { appStoreUrl, googlePlayUrl } = {}) {
  const apple = clean(appStoreUrl);
  const play = clean(googlePlayUrl);
  if (platform === "ios") return apple ? { store: "app_store", url: apple } : null;
  if (platform === "android") return play ? { store: "google_play", url: play } : null;
  if (apple) return { store: "app_store", url: apple };
  if (play) return { store: "google_play", url: play };
  return null;
}

/** The pill button's words. */
export function storeLabel(store) {
  return store === "google_play" ? "Get it on Google Play →" : "Get it on the App Store →";
}

/** "The RPC app is here! 🎀": the banner name, else the studio's display name. */
export function bannerTitle(bannerName, studioName) {
  const n = (typeof bannerName === "string" && bannerName.trim()) || studioName || "studio";
  return `The ${n} app is here! 🎀`;
}

/** Hidden for 30 days after ✕ on this device. */
export function bannerHidden(dismissedAt, now) {
  const at = Number(dismissedAt);
  if (!dismissedAt || !Number.isFinite(at)) return false;
  return now - at < BANNER_HIDE_DAYS * DAY_MS;
}

/** Whether the banner shows: never in the native app, only with a store for this platform, not within 30 days of ✕. */
export function showAppBanner({ native, store, dismissedAt, now }) {
  if (native) return false;
  if (!store) return false;
  return !bannerHidden(dismissedAt, now);
}

/** The old "Add to home screen" card is the fallback only when neither link is set. */
export function oldInstallCardShows(links) {
  return !hasStoreLink(links);
}

/** Read the ✕ time from storage; null when absent or storage is unavailable. */
export function readDismissed(storage, key) {
  try {
    const v = storage?.getItem(key);
    const n = v == null ? NaN : Number(v);
    return Number.isFinite(n) ? n : null;
  } catch {
    return null;
  }
}

/** Write the ✕ time; returns false when storage is unavailable (it then hides for the visit only). */
export function writeDismissed(storage, key, now) {
  try {
    storage?.setItem(key, String(now));
    return !!storage;
  } catch {
    return false;
  }
}

// Studios with a shipped store icon in public/app-icons/{slug}.png; the rest
// use the studio's own generated icon.
export const SHIPPED_ICONS = new Set(["reformcollective"]);
export function appIconSrc(slug) {
  return SHIPPED_ICONS.has(slug) ? `/app-icons/${slug}.png` : "/icon/192";
}

// The same host rules as the database checks (studios_app_store_url_host,
// studios_google_play_url_host, studios_app_banner_name_len), so the form can
// say what is wrong before the database refuses it.
export function isAppStoreUrl(u) { return /^https:\/\/apps\.apple\.com\//.test(String(u ?? "")); }
export function isGooglePlayUrl(u) { return /^https:\/\/play\.google\.com\//.test(String(u ?? "")); }
export function bannerNameOk(n) { const s = String(n ?? "").trim(); return s.length >= 1 && s.length <= 30; }

// Decision 130 (a): /install's store buttons. A phone sees only its own store;
// a desktop or unknown device sees both when both are set (App Store first),
// else the one that is set.
export function installStores(platform, links = {}) {
  if (platform === "ios" || platform === "android") {
    const one = storeFor(platform, links);
    return one ? [one] : [];
  }
  const apple = clean(links.appStoreUrl);
  const play = clean(links.googlePlayUrl);
  const out = [];
  if (apple) out.push({ store: "app_store", url: apple });
  if (play) out.push({ store: "google_play", url: play });
  return out;
}

// Decision 130 (a): where {member host}/get sends a visitor. The User-Agent is
// all a server sees (no touch points), so an iPad in desktop mode is "other"
// and goes to /install, which shows the App Store first on a desktop.
//   - inside the native app (StudiiorApp/1): the member home, never a store;
//   - neither link set: the member home;
//   - iOS: the App Store; Android: Google Play;
//   - other, or a phone whose own store link is empty: /install.
export function getTarget({ userAgent = "", appStoreUrl = null, googlePlayUrl = null } = {}) {
  const ua = String(userAgent ?? "");
  if (/\bStudiiorApp\/\d+\b/.test(ua)) return "/";
  const links = { appStoreUrl, googlePlayUrl };
  if (!hasStoreLink(links)) return "/";
  const platform = platformOf({ userAgent: ua });
  if (platform === "other") return "/install";
  const store = storeFor(platform, links);
  return store ? store.url : "/install";
}

/** The line under the /get link in Settings, Store apps. */
export const GET_LINK_LINE = "Use this one link in your Instagram bio and website buttons.";
export const GET_LINK_EMPTY = "Add a store link below and this link sends phones to it.";

// Decision 130 (b): /install and /instructor/install once the app is in a store.
// Store mode when the studio has a store link AND this visitor gets a button
// (a phone whose own link is empty keeps the home-screen page). The QR codes of
// the store links show on a desktop or unknown device only.
export function installPage(platform, links = {}) {
  const stores = installStores(platform, links);
  const storeMode = hasStoreLink(links) && stores.length > 0;
  return { storeMode, stores: storeMode ? stores : [], storeQrs: storeMode && platform === "other" };
}

/** The label under a store QR code. */
export function storeName(store) {
  return store === "google_play" ? "Google Play" : "App Store";
}

export const INSTALL_QR_LINE = "Scan with your phone to get the app";
