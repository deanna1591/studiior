// Decision 127: the launcher. Runs once per app start, on the bundled page.
//
// 1. Save the studio's public timetable (the same public_schedule endpoint the
//    website embed uses, Decision 123) so the offline page has something to
//    show. A failure here never stops the app opening.
// 2. Open the member app: the link the app was opened with, if the OS handed us
//    one for this studio's member host, otherwise the member app's home.
// If the member app cannot load, Capacitor shows offline.html (server.errorPath).

import { resolveDeepLink } from "./shell.mjs";

const cfg = window.STUDIIOR;
const studio = { slug: cfg.slug };
const SAVE_TIMEOUT_MS = 2500;

let linked = null;

function appPlugin() {
  const cap = window.Capacitor;
  return cap && cap.Plugins && cap.Plugins.App ? cap.Plugins.App : null;
}

async function saveTimetable() {
  if (!cfg.scheduleUrl || !cfg.publishableKey || !navigator.onLine) return;
  const ctrl = new AbortController();
  const t = setTimeout(() => ctrl.abort(), SAVE_TIMEOUT_MS);
  try {
    const res = await fetch(cfg.scheduleUrl, {
      method: "POST",
      signal: ctrl.signal,
      headers: {
        apikey: cfg.publishableKey,
        Authorization: "Bearer " + cfg.publishableKey,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ p_slug: cfg.slug }),
    });
    if (!res.ok) return;
    const data = await res.json();
    if (data && data.found) {
      localStorage.setItem(cfg.scheduleKey, JSON.stringify({ at: Date.now(), data }));
    }
  } catch (e) {
    // offline or slow: keep the copy we already have
  } finally {
    clearTimeout(t);
  }
}

async function launchLink() {
  const app = appPlugin();
  if (!app) return null;
  try {
    const r = await app.getLaunchUrl();
    return r && r.url ? resolveDeepLink(r.url, studio) : null;
  } catch (e) {
    return null;
  }
}

async function start() {
  const app = appPlugin();
  // A link can arrive while we are still on this page (iOS delivers it just
  // after launch); keep the latest one.
  if (app) {
    try {
      app.addListener("appUrlOpen", (e) => {
        const to = resolveDeepLink(e && e.url, studio);
        if (to) linked = to;
      });
    } catch (e) { /* no listener, no harm */ }
  }
  await saveTimetable();
  const target = linked || (await launchLink()) || cfg.memberOrigin + "/";
  window.location.replace(target);
}

start();
