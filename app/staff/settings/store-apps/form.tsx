"use client";

import { useFormState, useFormStatus } from "react-dom";
import { Notice, buttonQuietClass } from "@/components/ui";
import { saveStoreApps, type PlainState } from "../actions";

function Save() {
  const { pending } = useFormStatus();
  return <button className={buttonQuietClass} disabled={pending}>{pending ? "Saving…" : "Save"}</button>;
}

const field =
  "w-full rounded border border-line bg-surface px-2.5 py-1.5 text-[14px] text-ink";

export default function StoreAppsForm({
  androidPackage, fingerprints, teamId, bundleId, appStoreUrl, googlePlayUrl, bannerName, studioName,
}: {
  androidPackage: string;
  fingerprints: string;
  teamId: string;
  bundleId: string;
  appStoreUrl: string;
  googlePlayUrl: string;
  bannerName: string;
  studioName: string;
}) {
  const [state, action] = useFormState<PlainState, FormData>(saveStoreApps, null);

  return (
    <form action={action} className="max-w-2xl space-y-3">
      {state && <Notice kind={state.ok ? "ok" : "error"}>{state.message}</Notice>}

      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <p className="text-[13px] font-medium text-ink">Android</p>

        <label className="mt-2 block text-[12px] text-ink-2" htmlFor="android_package">
          Android package name (from PWABuilder)
        </label>
        <input id="android_package" name="android_package" defaultValue={androidPackage}
               placeholder="app.studiior.yourstudio" className={`${field} mt-1`} />

        <label className="mt-3 block text-[12px] text-ink-2" htmlFor="android_sha256_fingerprints">
          SHA-256 certificate fingerprints (from Play Console → Setup → App integrity; one per line or comma-separated)
        </label>
        <textarea id="android_sha256_fingerprints" name="android_sha256_fingerprints" rows={3}
                  defaultValue={fingerprints}
                  placeholder="AA:BB:CC:…:99" className={`${field} mt-1 font-mono text-[12px]`} />
      </div>

      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <p className="text-[13px] font-medium text-ink">iPhone</p>

        <label className="mt-2 block text-[12px] text-ink-2" htmlFor="ios_team_id">
          Apple Team ID (10 characters, from developer.apple.com → Membership)
        </label>
        <input id="ios_team_id" name="ios_team_id" defaultValue={teamId}
               placeholder="ABCDE12345" maxLength={10} className={`${field} mt-1 w-40`} />

        <label className="mt-3 block text-[12px] text-ink-2" htmlFor="ios_bundle_id">
          iOS bundle ID
        </label>
        <input id="ios_bundle_id" name="ios_bundle_id" defaultValue={bundleId}
               placeholder="app.studiior.yourstudio" className={`${field} mt-1`} />
      </div>

      {/* Decision 130: once a link is set, members on the web see "The app is here" on Home. */}
      <div className="rounded border border-line bg-surface px-3.5 py-3">
        <p className="text-[13px] font-medium text-ink">Store links</p>
        <p className="mt-0.5 text-[12px] leading-[18px] text-ink-3">
          Once your app is live, add its link here. Members on the web then see a card on Home
          sending them to the store for their phone. Leave a link empty until that store has approved the app.
        </p>

        <label className="mt-2 block text-[12px] text-ink-2" htmlFor="app_store_url">App Store link</label>
        <input id="app_store_url" name="app_store_url" defaultValue={appStoreUrl} type="url"
               placeholder="https://apps.apple.com/…" className={`${field} mt-1`} />

        <label className="mt-3 block text-[12px] text-ink-2" htmlFor="google_play_url">Google Play link</label>
        <input id="google_play_url" name="google_play_url" defaultValue={googlePlayUrl} type="url"
               placeholder="https://play.google.com/store/apps/details?id=…" className={`${field} mt-1`} />

        <label className="mt-3 block text-[12px] text-ink-2" htmlFor="app_banner_name">
          Name on the banner (optional, up to 30 characters)
        </label>
        <input id="app_banner_name" name="app_banner_name" defaultValue={bannerName} maxLength={30}
               placeholder={studioName} className={`${field} mt-1 w-64`} />
        <p className="mt-1 text-[12px] text-ink-3">
          The card reads &ldquo;The {bannerName.trim() || studioName || "studio"} app is here! 🎀&rdquo;. Empty uses your studio name.
        </p>
      </div>

      <div><Save /></div>
    </form>
  );
}
