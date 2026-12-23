// Decision 152, build 4 — the Home banner can be put away by the member.
//
// It stays put away ON THAT DEVICE (the browser's own storage, nothing is
// written to the studio's data), per season, so next year's banner shows again.
// The What's on card is separate and always stays. Pure, so the node test
// (test/wrapped-banner.test.mjs) and the component share it. A browser with
// storage switched off simply keeps showing the banner.

const PREFIX = "studiior:wrapped-banner-dismissed:";

/** The storage key for one season's banner. */
export function bannerKey(seasonId) {
  return PREFIX + String(seasonId ?? "").trim();
}

/** Was this season's banner dismissed on this device? */
export function bannerDismissed(storage, seasonId) {
  if (!seasonId) return false;
  try {
    return storage?.getItem(bannerKey(seasonId)) === "1";
  } catch {
    return false;
  }
}

/** Remember the dismissal on this device. Returns whether it could be stored. */
export function dismissBanner(storage, seasonId) {
  if (!seasonId) return false;
  try {
    storage?.setItem(bannerKey(seasonId), "1");
    return storage?.getItem(bannerKey(seasonId)) === "1";
  } catch {
    return false;
  }
}
