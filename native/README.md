# RPC Pilates Studio app (Decision 127)

A Capacitor shell that opens the studio's hosted member app
(`https://reformcollective.studiior.app`). Every web deploy reaches the app
straight away; a store release is needed only when this folder changes.

Everything studio-specific comes from `studio.json`. `scripts/sync-config.mjs`
writes the Capacitor config, the iOS Associated Domains, the Android App Link,
the bundle and package id, the app name and the permission sentences from it.
Never edit `capacitor.config.json` by hand; `test/native-shell.test.mjs` fails
if it differs from what `studio.json` produces.

| File | What it is |
|---|---|
| `studio.json` | slug, display name, app id, version, background colour, accent (the Android notification colour), icon |
| `android/app/google-services.json` | the Firebase client config for push (project studiior-b12f4). Not a secret; the service account lives only in Vercel |
| `lib/shell.mjs` | the rules: config from studio.json, which links open in the app |
| `www/index.html` | the first page: looks like the splash, saves the public timetable, opens the member app |
| `www/offline.html` | shown when the member app cannot load: the last saved timetable and Try again |
| `ios/`, `android/` | the native projects (no team, no certificate, no keystore in them) |
| `../scripts/native-build.sh` | builds the Android `.aab` and the iOS archive |

## Build

```bash
./scripts/native-build.sh                       # Android .aab + iOS archive (unsigned without a team)
STUDIIOR_IOS_TEAM=ABCDE12345 ./scripts/native-build.sh --ios               # signed archive + .ipa
STUDIIOR_IOS_TEAM=ABCDE12345 ./scripts/native-build.sh --ios --upload-ios  # straight to TestFlight
```

Output goes to `native/build/` (gitignored): `reformcollective-<version>-<build>.aab`,
`.xcarchive`, and `ipa-<build>/App.ipa`. The build number is minutes since
1 January 2026, so each build is higher than the last.

The Android upload key is made the first time, in `~/.studiior-keys/`
(`reformcollective-upload.jks` and `reformcollective-upload.properties`).
**Back both files up** (a password manager or an encrypted drive). Never put
them in the repo or in chat.

Needs, once on a Mac: Xcode, `brew install node@22 openjdk@21 cocoapods`,
`brew install --cask android-commandlinetools`, and the Android SDK licences
accepted (`sdkmanager --licenses`).

## Once: Apple (Xcode and App Store Connect)

1. **Xcode, sign in.** Xcode > Settings > Accounts > + > Apple ID. Sign in with
   the Apple Developer account that will own the app. Select the team and note
   its **Team ID** (10 characters, shown under Membership on
   developer.apple.com).
   **Register one iPhone on the team.** Plug the iPhone into the Mac with Xcode
   open, unlock it and tap Trust (Window > Devices and Simulators shows it).
   On the iPhone turn on Settings > Privacy & Security > Developer Mode, restart
   and confirm. Then, in `native/`, build once for the phone with registration
   allowed (it adds the phone to the team and makes the development certificate):
   `xcodebuild -project ios/App/App.xcodeproj -scheme App -destination "id=<UDID>"
   -allowProvisioningUpdates -allowProvisioningDeviceRegistration
   DEVELOPMENT_TEAM=<TeamID> CODE_SIGN_STYLE=Automatic build` (the UDID is in
   `xcrun devicectl list devices`).
   Automatic signing signs an archive for development first, and a development
   profile needs at least one registered device; without one the build stops
   with "Your team has no devices".
2. **The bundle id.** developer.apple.com > Certificates, Identifiers & Profiles >
   Identifiers > +. App IDs, App. Description "RPC Pilates Studio", Bundle ID
   (explicit) `app.studiior.reformcollective`. Tick **Associated Domains**.
   Leave Push Notifications for Step 20b. Register.
3. **The app record.** appstoreconnect.apple.com > Apps > + > New App. iOS,
   name "RPC Pilates Studio", language English, bundle id
   `app.studiior.reformcollective`, SKU `reformcollective`, Full Access.
4. **Universal Links.** In the staff app, Settings > Store apps: enter the Team ID
   and the bundle id `app.studiior.reformcollective`, Save. Then check
   `https://reformcollective.studiior.app/.well-known/apple-app-site-association`
   shows `<TeamID>.app.studiior.reformcollective`.
5. **Build and upload.** `STUDIIOR_IOS_TEAM=<TeamID> ./scripts/native-build.sh --ios --upload-ios`.
   The first time, Xcode asks for the login keychain password to make the
   distribution certificate; allow it. Or open
   `native/build/reformcollective-*.xcarchive` in Xcode (Window > Organizer) and
   choose Distribute App > App Store Connect.
6. **TestFlight.** After processing (about 10 to 30 minutes) the build appears
   under TestFlight. Answer the export compliance question if asked (the app
   declares no non-exempt encryption). Add yourself under Internal Testing and
   install with the TestFlight app.
7. **Before review (App Store tab):**
   - Privacy Policy URL and a Support URL.
   - App Privacy: name, email, phone (account), purchase history, coarse and
     precise location (check-in only, not tracking), photos only if a member
     uploads one. Nothing used for tracking.
   - Sign-in required: give App Review a working **demo member login** for
     Reform with a plan that can book, in App Review Information.
   - Review notes: "RPC Pilates Studio is a reformer Pilates studio in Manila.
     The app books in-person classes at the studio. Memberships and class packs
     are for in-person physical services and are paid through the studio's own
     payment provider (guideline 3.1.3(e)). Members delete their account in
     Account > Profile > Delete my account."
   - Screenshots for 6.9" and 6.5" iPhone (iPhone only; iPad is not supported).

## Once: Google Play (Play Console)

1. **Create the app.** play.google.com/console > Create app. Name
   "RPC Pilates Studio", App, Free, accept the declarations.
2. **Play App Signing.** Release > Setup > App signing: keep "Use Google-generated
   key". Our `.aab` is signed with the upload key; Google re-signs it.
3. **First upload.** Testing > Internal testing > Create new release > upload
   `native/build/reformcollective-<version>-<build>.aab` > Save > Review > Start
   rollout. Add testers (your Google account) under Testers and open the opt-in
   link on your phone.
4. **App Links.** Release > Setup > App signing: copy the **SHA-256** of the
   *App signing key certificate* (and the upload key certificate too). In the
   staff app, Settings > Store apps: package `app.studiior.reformcollective`,
   paste both fingerprints, Save. Check
   `https://reformcollective.studiior.app/.well-known/assetlinks.json`.
5. **Store listing and policy forms.**
   - Data safety: the same data as Apple's list. Account deletion URL:
     `https://reformcollective.studiior.app/account/delete`.
   - App access: the same demo member login as for Apple.
   - Location permission is used only while the member checks in.
   - Content rating questionnaire, target audience 18+, privacy policy URL.

## Once: Supabase email templates

The signup confirmation, password reset and email change emails link straight to
the member host, so they open the app. The three files are
`supabase/templates/confirmation.html`, `recovery.html` and `email_change.html`.
Paste each into the hosted dashboard: Authentication > Email Templates >
Confirm signup, Reset password, Change email address. Keep the subjects as they
are.

## Push notifications (Decision 128, from 1.1.0)

- The app uses the Capacitor Push Notifications plugin. iOS signs with the
  Push Notifications capability (`aps-environment` production, written by
  `sync-config`), so TestFlight and App Store builds receive pushes and a debug
  build run from Xcode does not. Automatic signing adds Push to the App ID.
- Android: `POST_NOTIFICATIONS`, the white `ic_stat_notify` icon (made from the
  studio icon's shape by `make-assets`) and the accent colour from
  `studio.json`, written by `sync-config`.
- The member app asks once, after the first booking, and Profile has a Push
  notifications switch for the phone. Outside the app neither appears.
- Sending happens on the server: the four Vercel variables `APNS_KEY_P8`,
  `APNS_KEY_ID`, `APNS_TEAM_ID`, `FCM_SERVICE_ACCOUNT_JSON`, then the owner
  presses Connect push notifications in Settings > Store apps, and Send a test
  push to my devices.
