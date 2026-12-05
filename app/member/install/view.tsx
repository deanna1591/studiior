import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { anonStudio } from "@/lib/anon-studio";
import { currentMemberOrigin } from "@/lib/tenant";
import { installWelcome } from "@/lib/pwa";
import { themeVars, accentRamp, neutralAccent, type PresetKey } from "@/lib/theme";
import InstallActions from "@/components/member/install-actions";
import { InstallSteps } from "@/components/member/install-hint";
import Link from "next/link";
import { appIconSrc, installPage, platformOf, storeLabel, storeName, INSTALL_QR_LINE } from "@/lib/app-banner";
import { qrSvg as drawQr, storeQrs } from "@/lib/install-qr";

/**
 * Decision 51 + Decision 54 — the public Install page, for a website's
 * "Download the app" button. No login: it resolves the studio through the anon
 * lookup like the login screen. The word "Studiior" never appears.
 *
 * Decision 54 tightening:
 *  - the QR shows ONLY on a desktop (a phone visitor is already on their phone);
 *  - a phone sees ONLY its own platform's steps, the other folded away;
 *  - steps are large, one per line, with the real icons drawn inline as SVG;
 *  - an in-app-browser warning (Instagram/Facebook open a webview that cannot
 *    add to the home screen);
 *  - the Install button shows only on Android, where beforeinstallprompt fires.
 *
 * Decision 130 (b): once the studio has a store link and this visitor gets a
 * store button, the page shows only the heading and the store: a phone its own
 * store button, a desktop or unknown device the buttons and a QR of each store
 * link. No home-screen steps, no page QR. With no store link, as above.
 */

// --- inline icons (drawn, never an emoji) -----------------------------------
const ic = "inline-block h-[1.15em] w-[1.15em] shrink-0 align-[-0.2em]";
function ShareIcon() { // iOS Safari share — square with an up arrow
  return (
    <svg viewBox="0 0 24 24" fill="none" className={ic} aria-hidden stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
      <path d="M12 3v12M12 3l-4 4M12 3l4 4" />
      <path d="M6 11v8a1 1 0 0 0 1 1h10a1 1 0 0 0 1-1v-8" />
    </svg>
  );
}
function AddSquareIcon() { // Add to Home Screen — plus in a rounded square
  return (
    <svg viewBox="0 0 24 24" fill="none" className={ic} aria-hidden stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
      <rect x="3.5" y="3.5" width="17" height="17" rx="4" />
      <path d="M12 8v8M8 12h8" />
    </svg>
  );
}
function DotsVertIcon() { // Chrome ⋮
  return (
    <svg viewBox="0 0 24 24" fill="currentColor" className={ic} aria-hidden>
      <circle cx="12" cy="5" r="1.7" /><circle cx="12" cy="12" r="1.7" /><circle cx="12" cy="19" r="1.7" />
    </svg>
  );
}
function DotsHorizIcon() { // in-app browser ⋯
  return (
    <svg viewBox="0 0 24 24" fill="currentColor" className={ic} aria-hidden>
      <circle cx="5" cy="12" r="1.7" /><circle cx="12" cy="12" r="1.7" /><circle cx="19" cy="12" r="1.7" />
    </svg>
  );
}

export default async function InstallView({ which }: { which: "member" | "instructor" }) {
  const studio = await anonStudio();
  if (!studio?.name) notFound();

  const preset = (studio.theme_preset ?? "warm") as PresetKey;
  const accent = studio.accent_color ?? neutralAccent(preset);
  const vars = themeVars(preset, accent) as React.CSSProperties;
  const ramp = accentRamp(accent, preset);

  const origin = currentMemberOrigin() ?? "";
  const path = which === "instructor" ? "/instructor/install" : "/install";
  const appPath = which === "instructor" ? "/instructor" : "/";
  const pageUrl = `${origin}${path}`;
  const appUrl = `${origin}${appPath}`;

  const appLabel = which === "instructor" ? `${studio.name} · Instructors` : studio.name;
  const welcome = which === "instructor"
    ? `Add ${appLabel} to your home screen for one-tap access.`
    : installWelcome(studio.name, studio.install_welcome);

  const ua = (headers().get("user-agent") ?? "").toLowerCase();
  const isIOS = /iphone|ipad|ipod/.test(ua);
  const isAndroid = /android/.test(ua);
  const isDesktop = !isIOS && !isAndroid;
  // An in-app webview (Instagram / Facebook / Messenger) cannot add to the home
  // screen — they need to open the real browser first.
  const inApp = /instagram|fban|fbav|fb_iab|line\/|messenger/.test(ua);

  // Decision 130 (b): store mode when the studio has a store link and this
  // visitor gets a button (a phone sees its own store; a desktop or unknown
  // device both, App Store first, with a QR of each store link).
  const page = installPage(platformOf({ userAgent: headers().get("user-agent") ?? "" }),
    { appStoreUrl: studio.app_store_url ?? null, googlePlayUrl: studio.google_play_url ?? null });
  const qrs = page.storeQrs ? await storeQrs(page.stores) : [];

  // Without a store: the QR of this page is for a DESKTOP visitor to scan with a
  // phone, never shown on a phone.
  const qrSvg = isDesktop && !page.storeMode ? await drawQr(pageUrl) : null;

  const step = "flex items-start gap-2.5 text-[15px] leading-6 text-ink";
  const Ios = (
    <section className="m-card p-4">
      <h2 className="m-head text-[15px] text-ink">On iPhone (Safari)</h2>
      <ol className="mt-3 space-y-3">
        <li className={step}><span className="num shrink-0 text-ink-3">1.</span><span className="flex-1">Tap <ShareIcon /> at the bottom of Safari.</span></li>
        <li className={step}><span className="num shrink-0 text-ink-3">2.</span><span className="flex-1">Scroll and tap <AddSquareIcon /> <span className="font-medium">Add to Home Screen</span>.</span></li>
        <li className={step}><span className="num shrink-0 text-ink-3">3.</span><span className="flex-1">Tap <span className="font-medium">Add</span> (top right).</span></li>
        <li className={step}><span className="num shrink-0 text-ink-3">4.</span><span className="flex-1">Open {appLabel} from your home screen.</span></li>
      </ol>
    </section>
  );
  const Android = (
    <section className="m-card p-4">
      <h2 className="m-head text-[15px] text-ink">On Android (Chrome)</h2>
      <ol className="mt-3 space-y-3">
        <li className={step}><span className="num shrink-0 text-ink-3">1.</span><span className="flex-1">Tap <span className="font-medium">Install</span> below (when offered), or <DotsVertIcon /> at the top right of Chrome.</span></li>
        <li className={step}><span className="num shrink-0 text-ink-3">2.</span><span className="flex-1">Tap <span className="font-medium">Add to Home screen</span>.</span></li>
        <li className={step}><span className="num shrink-0 text-ink-3">3.</span><span className="flex-1">Tap <span className="font-medium">Install</span> / <span className="font-medium">Add</span>.</span></li>
        <li className={step}><span className="num shrink-0 text-ink-3">4.</span><span className="flex-1">Open it from your home screen.</span></li>
      </ol>
    </section>
  );

  const other = (label: string, node: React.ReactNode) => (
    <details className="m-card px-4 py-3">
      <summary className="cursor-pointer text-[14px] font-medium text-ink-2">{label}</summary>
      <div className="mt-3">{node}</div>
    </details>
  );

  return (
    <div style={vars} className="min-h-dvh bg-paper">
      <div className="mx-auto flex max-w-lg flex-col items-center px-4 py-10 text-center">
        <span className="flex h-20 w-20 items-center justify-center rounded-3xl bg-white p-3 shadow-[0_8px_28px_rgb(0_0_0_/_0.18)]">
          {studio.logo_url ? (
            // eslint-disable-next-line @next/next/no-img-element
            <img src={studio.logo_url} alt="" className="h-full w-full object-contain" />
          ) : (
            <span className="text-[34px] font-semibold leading-none" style={{ color: ramp.text }}>
              {studio.name.slice(0, 1)}
            </span>
          )}
        </span>
        <h1 className="m-title mt-4 text-ink">{appLabel}</h1>
        {/* Decision 127 (a): inside the native app, one line instead of the steps. */}
        <InstallSteps inShell={
          <>
            <p className="m-body mt-2 max-w-[34ch] text-ink-2">You&rsquo;re already in the {studio.name} app.</p>
            <Link href={appPath} className="m-sub mt-4 font-medium" style={{ color: "var(--lime-text)" }}>
              Go to Home →
            </Link>
          </>
        }>
          {page.storeMode ? (
            <div data-testid="install-store" className="mt-6 flex w-full flex-col items-center gap-3">
              {page.stores.map((store) => (
                <a key={store.store} href={store.url} target="_blank" rel="noopener noreferrer"
                   data-store={store.store}
                   className="m-press inline-flex items-center gap-2.5 rounded-full py-2 pl-2 pr-5 text-[15px] font-semibold"
                   style={{ background: ramp.fill, color: ramp.onSolid }}>
                  {/* eslint-disable-next-line @next/next/no-img-element */}
                  <img src={appIconSrc(studio.slug ?? "")} alt="" width={32} height={32} className="h-8 w-8 rounded-[8px] bg-white" />
                  {storeLabel(store.store)}
                </a>
              ))}
              {/* Desktop or unknown device: a QR of each store link, to scan with a phone. */}
              {qrs.length > 0 && (
                <div data-testid="install-store-qrs" className="mt-6 flex w-full flex-col items-center">
                  <div className="flex justify-center gap-4">
                    {qrs.map((q) => (
                      <figure key={q.store} data-store-qr={q.store} className="flex flex-col items-center">
                        <div className="rounded-2xl bg-white p-3 shadow-[0_2px_10px_rgb(0_0_0_/_0.08)]">
                          <div className="h-32 w-32 sm:h-36 sm:w-36 [&>svg]:h-full [&>svg]:w-full"
                               aria-label={`QR code to ${storeName(q.store)}`}
                               dangerouslySetInnerHTML={{ __html: q.svg }} />
                        </div>
                        <figcaption className="m-sub mt-2 font-medium text-ink">{storeName(q.store)}</figcaption>
                      </figure>
                    ))}
                  </div>
                  <p className="m-micro mt-3 text-ink-3">{INSTALL_QR_LINE}</p>
                </div>
              )}
            </div>
          ) : (
          <>
          <p className="m-body mt-2 max-w-[34ch] text-ink-2">{welcome}</p>

          {/* Desktop only: the QR of this page, for the visitor to scan with a phone. */}
          {qrSvg && (
            <>
              <div className="mt-6 rounded-2xl bg-white p-3 shadow-[0_2px_10px_rgb(0_0_0_/_0.08)]">
                <div className="h-40 w-40 [&>svg]:h-full [&>svg]:w-full"
                     aria-label="QR code to this page"
                     dangerouslySetInnerHTML={{ __html: qrSvg }} />
              </div>
              <p className="m-micro mt-2 text-ink-3">Scan to open this page on your phone.</p>
            </>
          )}

          {/* An in-app webview can't install — tell them how to escape it. */}
          {(inApp || !isDesktop) && (
            <p className="mt-5 w-full rounded-xl px-3 py-2.5 text-left text-[13px] leading-[19px] text-ink"
               style={{ background: "var(--coral-tint)" }}>
              If you opened this in Instagram or Facebook, tap <DotsHorizIcon /> and
              {" "}<span className="font-medium">&lsquo;Open in browser&rsquo;</span> first.
            </p>
          )}

          {/* The viewer's own platform's steps; the other folded away. Desktop
              shows both since they'll finish on a phone. */}
          <div className="mt-6 w-full space-y-3 text-left">
            {isIOS && <>{Ios}{other("Using an Android phone?", Android)}</>}
            {isAndroid && <>{Android}{other("Using an iPhone?", Ios)}</>}
            {isDesktop && <>{Ios}{Android}</>}
          </div>

          {/* The native Install prompt: only on Android where beforeinstallprompt fires. */}
          <div className="w-full">
            <InstallActions appUrl={appUrl} android={isAndroid}
                            accentFill={ramp.fill} accentOnSolid={ramp.onSolid} />
          </div>
          </>
          )}
        </InstallSteps>
      </div>
    </div>
  );
}
