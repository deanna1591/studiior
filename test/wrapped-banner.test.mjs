import { test } from "node:test";
import assert from "node:assert/strict";
import { bannerKey, bannerDismissed, dismissBanner } from "../lib/wrapped-banner.mjs";

// Decision 152, build 4: the Home banner can be put away on that device.
function fakeStorage() {
  const m = new Map();
  return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => { m.set(k, String(v)); }, size: () => m.size };
}

test("the banner shows until it is dismissed, then stays dismissed on that device", () => {
  const device = fakeStorage();
  assert.equal(bannerDismissed(device, "s1"), false);
  assert.equal(dismissBanner(device, "s1"), true);
  assert.equal(bannerDismissed(device, "s1"), true);
  // a later visit reads the same storage
  assert.equal(bannerDismissed(device, "s1"), true);
});

test("it is per device and per season", () => {
  const phone = fakeStorage(), laptop = fakeStorage();
  dismissBanner(phone, "s1");
  assert.equal(bannerDismissed(laptop, "s1"), false, "another device still shows it");
  assert.equal(bannerDismissed(phone, "s2"), false, "next season's banner shows again");
  assert.notEqual(bannerKey("s1"), bannerKey("s2"));
});

test("no season, no storage or storage that throws: the banner simply keeps showing", () => {
  assert.equal(bannerDismissed(fakeStorage(), ""), false);
  assert.equal(bannerDismissed(null, "s1"), false);
  assert.equal(dismissBanner(null, "s1"), false);
  const broken = { getItem() { throw new Error("blocked"); }, setItem() { throw new Error("blocked"); } };
  assert.equal(bannerDismissed(broken, "s1"), false);
  assert.equal(dismissBanner(broken, "s1"), false);
});

test("dismissing writes one small key and nothing about the member", () => {
  const device = fakeStorage();
  dismissBanner(device, "season-id");
  assert.equal(device.size(), 1);
  assert.equal(device.getItem(bannerKey("season-id")), "1");
});
