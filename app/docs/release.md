# Release build notes (Isghaa / إصغاء)

Status as of the release-security layer (2026-12-19). Nothing here is a
store submission; signing identities are placeholders until the owner
creates them. No secrets live in this repo.

## Dev tunnel is debug-only

The temporary Kaggle dev tunnel (`lib/dev_endpoint.dart`) is gated by
`kDevTunnelEnabled = kDebugMode`:

- Profile/release: no drawer section, no settings screen (route also
  gated in `main.dart`), the tasmee analyze button never reads or uses
  a saved tunnel address/key, the tunnel client refuses to construct,
  and any address/key left on the device by a debug install is wiped
  automatically instead of staying as a sleeping secret.
- The privacy inventory in settings does not list the dev entries
  outside debug. They remain in the local-data registry so backups
  always exclude them and delete-all always removes them.
- Even in debug the tunnel address must be https and redirects are not
  followed.

## Backend endpoint

- Production builds must pass the backend at build time:
  `--dart-define=ISGHAA_API_BASE_URL=https://…`
- Without it, profile/release builds have no default endpoint (the
  `http://10.0.2.2:8000` emulator default exists in debug only) and
  analysis fails closed locally with `BACKEND_NOT_CONFIGURED` — audio
  is never uploaded to a dev address or over cleartext.
- Outside debug the analysis client requires an https base URL and
  does not follow redirects (token/audio go only to the configured
  host).

## Android

Build-environment state, missing toolchain pieces, signing steps, and
store gates: `docs/android-build.md` (no Android build has been
verified on the dev machine yet — no JDK/Android SDK installed there).

### Trial debug APK (GitHub Actions)

`.github/workflows/android-apk.yml` builds a debug APK on every push
to `main` (and on manual dispatch) and uploads it as the
`isghaa-debug-apk` artifact (kept 14 days). To try it on a phone:

1. Open the repo's **Actions** tab → **Android debug APK** → latest
   successful run.
2. Download the **isghaa-debug-apk** artifact and unzip it.
3. Install `app-debug.apk` on an Android phone, allowing install
   from unknown sources when prompted.

This is a debug-signed trial build for testing only — not a store
release, and it carries no production backend endpoint (analysis
fails closed unless a dev endpoint is configured in the app).

- Permissions (main manifest): `RECORD_AUDIO` (recitation, on user
  tap), `INTERNET` (analysis upload + reciter downloads),
  `ACCESS_COARSE_LOCATION`/`ACCESS_FINE_LOCATION` (optional, only on
  the explicit "use my location" tap; coarse is enough for prayer
  times/qibla, fine is declared because some devices return no fix
  without it), `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`, and
  `SCHEDULE_EXACT_ALARM` (exact adhan/wird alarms; on Android 14+ the
  user grants it in settings — expect a Play policy declaration for
  exact alarms as a prayer/alarm use case). Debug/profile manifests
  add only `INTERNET` for tooling and are not in release.
- `usesCleartextTraffic="false"` explicitly: https only in release.
- `allowBackup="false"`: no automatic cloud backup / device-transfer
  copy of app data (progress, family, kids-lock fingerprint, any old
  dev setting). The in-app manual backup is the supported path and
  excludes secrets.
- Exported components: only the launcher activity; notification
  receivers are `exported="false"`. `debuggable` is not set, so
  release builds are not debuggable.
- Signing placeholder: release signs with debug keys unless
  `android/key.properties` exists (git-ignored along with `*.jks` /
  `*.keystore`). A debug-signed release build is for local testing
  only and is **not publishable**. Before any store build the owner
  must create an upload keystore, add `key.properties`
  (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`), and keep
  both out of git.
- `applicationId = app.muaalem.muaalem_app` is a placeholder to
  confirm before first store submission (it cannot change afterwards).

## iOS

- No `NSAppTransportSecurity` exception: ATS default (https only)
  applies. Do not add arbitrary-loads exceptions for dev endpoints.
- Usage descriptions present for microphone and when-in-use location,
  both tied to explicit user taps; no background location, no
  background modes.
- Signing placeholder: automatic signing with no `DEVELOPMENT_TEAM`
  set; the owner must select their team before archive/TestFlight.
- `PRODUCT_BUNDLE_IDENTIFIER = app.muaalem.muaalemApp` is a
  placeholder to confirm (and align with Android if desired) before
  first submission.

## Suggested store-build flags (owner decision, not yet adopted)

- `--obfuscate --split-debug-info=<dir kept private>` for Dart code
  obfuscation; keep the symbol files for crash symbolication.
- Bump `version` in `pubspec.yaml` per release; `1.0.0+1` is the
  initial placeholder. Keep `lib/app_version.dart` in sync (guard
  test) and follow the schema-migration checklist in
  `docs/versioning-and-migrations.md` whenever a local-data shape
  changes.
