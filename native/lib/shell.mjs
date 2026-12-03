// Decision 127: the native shell's rules, in one pure module.
//
// Everything studio-specific in the shell comes from native/studio.json through
// these functions: the Capacitor config (scripts/sync-config.mjs writes it), the
// launcher's deep-link rule (copied into www/ at sync), and the test
// (test/native-shell.test.mjs). No I/O, no imports, so `node --test` runs it.
//
// The native code (ios/App/App/AppDelegate.swift and
// android/.../MainActivity.java) applies the SAME deep-link rule as
// resolveDeepLink below: https, and exactly the member host. Change one, change
// all three.

const SLUG = /^[a-z0-9][a-z0-9-]{1,62}$/;
const APP_ID = /^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*){2,}$/;
const HEX = /^#[0-9A-F]{6}$/;

// The hosts a checkout may open inside the app (Decision 127 part 3). Any other
// host opens in the system browser, as Capacitor does by default.
export const CHECKOUT_HOSTS = ["checkout.xendit.co", "checkout-staging.xendit.co"];

/** Throws with a sentence naming the field when studio.json is not usable. */
export function validateStudio(s) {
  if (!s || typeof s !== "object") throw new Error("studio.json is not an object");
  if (!SLUG.test(s.slug ?? "")) throw new Error("studio.json slug must be the studio's lowercase slug");
  if (typeof s.displayName !== "string" || s.displayName.trim() === "") throw new Error("studio.json displayName is empty");
  if (!APP_ID.test(s.appId ?? "")) throw new Error("studio.json appId must be reverse-DNS, e.g. app.studiior.reformcollective");
  if (!HEX.test(s.background ?? "")) throw new Error("studio.json background must be #RRGGBB (upper case)");
  if (s.statusBarText !== "dark" && s.statusBarText !== "light") throw new Error('studio.json statusBarText must be "dark" or "light"');
  if (s.accent != null && !HEX.test(s.accent)) throw new Error("studio.json accent must be #RRGGBB (upper case)");
  if (s.version != null && !/^\d+\.\d+\.\d+$/.test(s.version)) throw new Error("studio.json version must be MAJOR.MINOR.PATCH");
  if (s.memberDomain != null && !/^[a-z0-9.-]+\.[a-z]{2,}$/.test(s.memberDomain)) throw new Error("studio.json memberDomain is not a domain");
  return s;
}

/** The studio's member host, e.g. reformcollective.studiior.app. */
export function memberHost(s) {
  return `${s.slug}.${s.memberDomain ?? "studiior.app"}`;
}

/** The studio's member origin, e.g. https://reformcollective.studiior.app. */
export function memberOrigin(s) {
  return `https://${memberHost(s)}`;
}

/**
 * The Capacitor config for one studio, derived ONLY from studio.json.
 *
 * There is deliberately no server.url: the app starts on the bundled launcher
 * (www/index.html), which saves the public timetable for offline use and then
 * moves to the member host. allowNavigation keeps the member host and the
 * checkout inside the app; server.errorPath shows the bundled offline page when
 * any page fails to load.
 */
export function shellConfig(studio) {
  const s = validateStudio(studio);
  const host = memberHost(s);
  return {
    appId: s.appId,
    appName: s.displayName,
    webDir: "www",
    appendUserAgent: `StudiiorApp/1 (${s.slug})`,
    server: {
      androidScheme: "https",
      errorPath: "offline.html",
      allowNavigation: [host, ...CHECKOUT_HOSTS],
    },
    ios: {
      contentInset: "never",
      backgroundColor: s.background,
    },
    android: {
      backgroundColor: s.background,
    },
    plugins: {
      SplashScreen: {
        launchShowDuration: 1200,
        launchAutoHide: true,
        launchFadeOutDuration: 200,
        backgroundColor: s.background,
        showSpinner: false,
        androidScaleType: "CENTER_INSIDE",
        splashFullScreen: false,
        splashImmersive: false,
      },
      StatusBar: {
        // Capacitor's names: LIGHT = for a light background (dark text).
        style: s.statusBarText === "dark" ? "LIGHT" : "DARK",
        backgroundColor: s.background,
        overlaysWebView: false,
      },
      // Decision 128: a push that arrives while the app is open still shows.
      PushNotifications: {
        presentationOptions: ["alert", "sound"],
      },
      // Read by the native deep-link handlers, so neither names a studio.
      StudiiorShell: {
        slug: s.slug,
        memberHost: host,
      },
    },
  };
}

/**
 * Decision 127 parts 2 and 3. A link the OS hands the app (a Universal Link or
 * an App Link) is loaded in the app only when it is https on exactly this
 * studio's member host; anything else returns null and is left to the system.
 * Returns the URL to load (normalised, fragment kept) or null.
 */
export function resolveDeepLink(url, studio) {
  let u;
  try { u = new URL(String(url)); } catch { return null; }
  if (u.protocol !== "https:") return null;
  if (u.hostname.toLowerCase() !== memberHost(studio)) return null;
  if (u.username || u.password) return null;
  if (u.port && u.port !== "443") return null;
  return memberOrigin(studio) + u.pathname + u.search + u.hash;
}

/** The localStorage key the launcher saves the public timetable under. */
export function scheduleKey(studio) {
  return `studiior.schedule.${studio.slug}`;
}
