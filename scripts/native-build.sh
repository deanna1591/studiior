#!/usr/bin/env bash
#
# Decision 127: build the studio's native app (native/studio.json) for the stores.
#
#   ./scripts/native-build.sh                 Android .aab + iOS archive (and .ipa when signed)
#   ./scripts/native-build.sh --android       Android only
#   ./scripts/native-build.sh --ios           iOS only
#   ./scripts/native-build.sh --upload-ios    also upload the .ipa to App Store Connect (TestFlight)
#
# Environment (all optional):
#   STUDIIOR_IOS_TEAM     Apple Team ID (10 characters). Without it the iOS
#                         archive is built UNSIGNED, to prove it compiles; the
#                         TestFlight build needs it. It is public (it is in the
#                         app's apple-app-site-association file), not a secret.
#   STUDIIOR_BUILD_NUMBER the build number for both stores (default: minutes
#                         since 1 Jan 2026 UTC, so every build is higher than the
#                         last and it fits Android's versionCode limit).
#
# Signing never comes from the repo:
#   iOS      Xcode's automatic signing with the Apple account signed in to
#            Xcode (Xcode > Settings > Accounts). Nothing is stored here.
#   Android  an upload key generated ONCE into ~/.studiior-keys/ (outside the
#            repo): <slug>-upload.jks plus <slug>-upload.properties, both
#            chmod 600. The script prints where they are, never what is in them.
#            Back them up somewhere safe: Play App Signing holds the real app
#            signing key, but a lost upload key needs a reset through Play support.
#
# The offline timetable (Decision 127 part 5) needs the hosted Supabase URL and
# the PUBLISHABLE key, which this script reads from the linked project the way
# scripts/live-check.sh does. It is written only to native/www/config.js
# (gitignored) and into the built apps. Never printed.
#
# Output: native/build/<slug>-<version>-<build>.aab, .xcarchive and .ipa.

set -euo pipefail

want_android=1; want_ios=1; upload_ios=0
for a in "$@"; do
  case "$a" in
    --android) want_ios=0 ;;
    --ios) want_android=0 ;;
    --upload-ios) upload_ios=1 ;;
    *) echo "native-build: unknown option $a"; exit 2 ;;
  esac
done

cd "$(dirname "$0")/.."
REPO=$(pwd)
NATIVE="$REPO/native"

# Toolchain: Node 22+ for Capacitor 8, JDK 21 for Gradle, the Android SDK.
for n in /opt/homebrew/opt/node@22/bin /usr/local/opt/node@22/bin; do [ -x "$n/node" ] && PATH="$n:$PATH"; done
export PATH
node -e 'process.exit(+process.versions.node.split(".")[0] >= 22 ? 0 : 1)' \
  || { echo "native-build: needs Node 22 or newer (brew install node@22)"; exit 2; }
if [ -z "${JAVA_HOME:-}" ]; then
  for j in /opt/homebrew/opt/openjdk@21 /usr/local/opt/openjdk@21; do
    [ -d "$j/libexec/openjdk.jdk/Contents/Home" ] && export JAVA_HOME="$j/libexec/openjdk.jdk/Contents/Home"
  done
fi
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export LANG="${LANG:-en_US.UTF-8}"

slug=$(node -e 'console.log(require(process.argv[1]).slug)' "$NATIVE/studio.json")
version=$(node -e 'console.log(require(process.argv[1]).version || "1.0.0")' "$NATIVE/studio.json")
build="${STUDIIOR_BUILD_NUMBER:-$(( ($(date -u +%s) - 1767225600) / 60 ))}"
out="$NATIVE/build"
mkdir -p "$out"
echo "native-build: $slug $version ($build)"

# The publishable key for the offline timetable (optional; never printed).
REF=$(cat "$REPO/supabase/.temp/project-ref" 2>/dev/null || true)
if [ -n "$REF" ]; then
  KEY=$(supabase projects api-keys --project-ref "$REF" -o json 2>/dev/null \
    | python3 -c 'import json,sys; d=json.load(sys.stdin); print(next(k["api_key"] for k in d if k.get("name")=="anon"))' 2>/dev/null || true)
  if [ -n "$KEY" ]; then
    export STUDIIOR_SUPABASE_URL="https://$REF.supabase.co" STUDIIOR_PUBLISHABLE_KEY="$KEY"
  fi
fi
[ -n "${STUDIIOR_PUBLISHABLE_KEY:-}" ] || echo "native-build: no publishable key found; the offline page will have no saved timetable"

cd "$NATIVE"
npm ci --no-audit --no-fund >/dev/null
node scripts/sync-config.mjs
node scripts/make-assets.mjs
bg=$(node -e 'console.log(require(process.argv[1]).background)' "$NATIVE/studio.json")
npx capacitor-assets generate --ios --android \
  --iconBackgroundColor "$bg" --iconBackgroundColorDark "$bg" \
  --splashBackgroundColor "$bg" --splashBackgroundColorDark "$bg" >/dev/null
rm -f ios/App/App/Assets.xcassets/Splash.imageset/splash-2732x2732*.png
npx cap sync >/dev/null
echo "native-build: shell synced from studio.json"

if [ "$want_android" -eq 1 ]; then
  KEYDIR="$HOME/.studiior-keys"
  JKS="$KEYDIR/$slug-upload.jks"
  PROPS="$KEYDIR/$slug-upload.properties"
  if [ ! -f "$PROPS" ]; then
    mkdir -p "$KEYDIR"; chmod 700 "$KEYDIR"
    pw=$(openssl rand -base64 33 | tr -d '/+=' | cut -c1-32)
    "$JAVA_HOME/bin/keytool" -genkeypair -v -keystore "$JKS" -alias upload \
      -keyalg RSA -keysize 4096 -validity 10000 \
      -storepass "$pw" -keypass "$pw" \
      -dname "CN=$slug upload key, O=Studiior" >/dev/null 2>&1
    printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=upload\nkeyPassword=%s\n' "$JKS" "$pw" "$pw" > "$PROPS"
    unset pw
    chmod 600 "$JKS" "$PROPS"
    echo "native-build: generated the Android upload key (once): $JKS"
  fi
  # Make sure the SDK has what Capacitor 8 compiles against (no-op when present).
  SDKM="$(command -v sdkmanager || echo /opt/homebrew/share/android-commandlinetools/cmdline-tools/latest/bin/sdkmanager)"
  if [ -x "$SDKM" ] && [ ! -d "$ANDROID_HOME/platforms/android-36" ]; then
    # Licences must already be accepted (once: sdkmanager --licenses).
    "$SDKM" --sdk_root="$ANDROID_HOME" "platforms;android-36" "build-tools;36.0.0" "platform-tools" </dev/null >/dev/null
  fi
  ( cd android && STUDIIOR_UPLOAD_PROPERTIES="$PROPS" ./gradlew -q bundleRelease \
      -PstudiiorVersionCode="$build" -PstudiiorVersionName="$version" )
  aab="$out/$slug-$version-$build.aab"
  cp android/app/build/outputs/bundle/release/app-release.aab "$aab"
  echo "native-build: Android App Bundle  $aab"
  echo "native-build: upload key          $JKS (password file $PROPS)"
fi

if [ "$want_ios" -eq 1 ]; then
  command -v xcodebuild >/dev/null || { echo "native-build: Xcode is not installed"; exit 2; }
  archive="$out/$slug-$version-$build.xcarchive"
  common=(-project ios/App/App.xcodeproj -scheme App -configuration Release
          -destination "generic/platform=iOS" -archivePath "$archive"
          MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build")
  if [ -n "${STUDIIOR_IOS_TEAM:-}" ]; then
    # Sign the archive for distribution straight away. Automatic signing would
    # otherwise sign it for development first, and a development profile needs a
    # registered iPhone; an App Store profile needs none (Decision 127 note).
    xcodebuild "${common[@]}" -allowProvisioningUpdates \
      DEVELOPMENT_TEAM="$STUDIIOR_IOS_TEAM" CODE_SIGN_STYLE=Automatic \
      CODE_SIGN_IDENTITY="Apple Distribution" archive -quiet
    echo "native-build: iOS archive (signed) $archive"
    opts="$out/ExportOptions.plist"
    dest="export"; [ "$upload_ios" -eq 1 ] && dest="upload"
    cat > "$opts" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$dest</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$STUDIIOR_IOS_TEAM</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/ipa-$build" \
      -exportOptionsPlist "$opts" -allowProvisioningUpdates -quiet
    if [ "$upload_ios" -eq 1 ]; then
      echo "native-build: uploaded to App Store Connect; it appears in TestFlight after processing"
    else
      echo "native-build: iOS app (.ipa)      $(ls "$out/ipa-$build"/*.ipa)"
    fi
  else
    xcodebuild "${common[@]}" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO archive -quiet
    echo "native-build: iOS archive (UNSIGNED, set STUDIIOR_IOS_TEAM to sign) $archive"
  fi
fi
echo "native-build: done"
