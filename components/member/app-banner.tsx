"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { isNativeShell } from "@/lib/native-shell";
import {
  BANNER_LINE, bannerKey, bannerTitle, platformOf, readDismissed, showAppBanner,
  storeFor, storeLabel, writeDismissed, type StoreChoice,
} from "@/lib/app-banner";

/**
 * Decision 130: "The app is here". At the top of Home, on the web only (never in
 * the native shell, 127 (a)), sending the member to the store for their phone.
 * Mounts hidden and reveals itself after the client checks (shell, platform,
 * ✕ within 30 days on this device), so nothing flashes in the shell.
 */
export default function AppBanner({
  slug, studioName, bannerName, appStoreUrl, googlePlayUrl, iconSrc,
}: {
  slug: string; studioName: string; bannerName: string | null;
  appStoreUrl: string | null; googlePlayUrl: string | null; iconSrc: string;
}) {
  const [store, setStore] = useState<StoreChoice>(null);

  useEffect(() => {
    const choice = storeFor(
      platformOf({ userAgent: navigator.userAgent, maxTouchPoints: navigator.maxTouchPoints }),
      { appStoreUrl, googlePlayUrl });
    let storage: Storage | null = null;
    try { storage = window.localStorage; } catch { storage = null; }
    const show = showAppBanner({
      native: isNativeShell(window), store: choice,
      dismissedAt: readDismissed(storage, bannerKey(slug)), now: Date.now(),
    });
    setStore(show ? choice : null);
  }, [slug, appStoreUrl, googlePlayUrl]);

  if (!store) return null;

  const close = () => {
    let storage: Storage | null = null;
    try { storage = window.localStorage; } catch { storage = null; }
    writeDismissed(storage, bannerKey(slug), Date.now());
    setStore(null);
  };

  return (
    <div data-testid="app-banner" className="relative mb-4 overflow-hidden rounded-2xl p-4 pr-10"
         style={{
           background: "linear-gradient(135deg, #FFF7FA 0%, #FDE6EE 55%, #FAD3E1 100%)",
           border: "1.5px solid var(--accent-solid)",
         }}>
      <span aria-hidden className="pointer-events-none absolute right-12 top-2.5 text-[12px]"
            style={{ color: "var(--accent-solid)" }}>✦</span>
      <span aria-hidden className="pointer-events-none absolute bottom-3 right-5 text-[9px]"
            style={{ color: "var(--accent-solid)", opacity: 0.7 }}>✦</span>
      <div className="flex items-start gap-3">
        <span className="flex h-12 w-12 shrink-0 items-center justify-center overflow-hidden rounded-[12px] bg-white"
              style={{ boxShadow: "0 4px 14px rgba(232, 120, 160, 0.30)" }}>
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={iconSrc} alt="" width={48} height={48} className="h-12 w-12 rounded-[12px] object-cover" />
        </span>
        <div className="min-w-0 flex-1">
          <p className="m-head text-[15px] leading-5 text-ink">{bannerTitle(bannerName, studioName)}</p>
          <p className="m-sub mt-1 text-ink-2">{BANNER_LINE}</p>
          <a href={store.url} target="_blank" rel="noopener noreferrer" data-testid="app-banner-store"
             className="m-press mt-3 inline-block rounded-full px-4 py-2 text-[13px] font-semibold"
             style={{ background: "var(--accent-solid)", color: "var(--accent-on-solid)" }}>
            {storeLabel(store.store)}
          </a>
        </div>
      </div>
      <button onClick={close} aria-label="Hide for 30 days"
              className="m-press absolute right-2 top-2 rounded-full px-2 py-1 text-[13px] text-ink-3">
        ✕
      </button>
    </div>
  );
}

/**
 * Decision 130: the Settings "Your app" links. With a store for this platform,
 * the store first and the home-screen steps second; otherwise, as before.
 */
export function YourAppLinks({ studioName, bannerName, appStoreUrl, googlePlayUrl }: {
  studioName: string; bannerName: string | null; appStoreUrl: string | null; googlePlayUrl: string | null;
}) {
  const [store, setStore] = useState<StoreChoice>(null);
  useEffect(() => {
    setStore(storeFor(
      platformOf({ userAgent: navigator.userAgent, maxTouchPoints: navigator.maxTouchPoints }),
      { appStoreUrl, googlePlayUrl }));
  }, [appStoreUrl, googlePlayUrl]);
  const name = (bannerName ?? "").trim() || studioName;
  if (!store) {
    return (
      <Link href="/install" className="m-sub font-medium" style={{ color: "var(--lime-text)" }}>
        Add {studioName} to your home screen →
      </Link>
    );
  }
  return (
    <div className="space-y-2">
      <a href={store.url} target="_blank" rel="noopener noreferrer" data-testid="your-app-store"
         className="m-sub block font-medium" style={{ color: "var(--lime-text)" }}>
        Get the {name} app →
      </a>
      <Link href="/install" className="m-sub block text-ink-2">
        Or add it to your home screen →
      </Link>
    </div>
  );
}
