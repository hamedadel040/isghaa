# Release build notes (Isghaa / إصغاء)

Status as of the release-security layer (2026-12-19). Nothing here is a
store submission; signing identities are placeholders until the owner
creates them. No secrets live in this repo.

## Trial analysis endpoint is build-gated (fail-closed by default)

Entering a temporary trial analysis server (the Kaggle tunnel,
`lib/dev_endpoint.dart`) is gated by `kDevTunnelEnabled` in
`lib/trial_gate.dart`:

```dart
kDevTunnelEnabled = kDebugMode || kTrialEndpointEntryEnabled
// kTrialEndpointEntryEnabled =
//   bool.fromEnvironment('ISGHAA_TRIAL_ENDPOINT_ENTRY')
```

- Ordinary/store builds pass no dart-define, so the gate is closed:
  no drawer section, no settings screen (route also gated in
  `main.dart`), the tasmee analyze button never reads a saved trial
  address/key, the trial client refuses to construct, and any
  address/key left on the device by a debug/trial install is wiped
  automatically instead of staying as a sleeping secret. With no
  endpoint entered there is no network at all and the app says so
  honestly; manual tasmee keeps working.
- Only the release **trial** workflow
  (`.github/workflows/android-release-apk.yml`) passes
  `--dart-define=ISGHAA_TRIAL_ENDPOINT_ENTRY=true`, so the signed
  trial APK shows «إعدادات تجربة التحليل» in the drawer. No server
  address or key is baked in: the user runs the Kaggle notebook
  themselves and pastes the printed URL + key. Store/production
  builds must never pass this define.
- The trial server speaks the real backend contract (v3:
  register → analyze 202 → poll) behind an `X-API-Key` gate; the
  app sends the gate key plus its own trial-only device identity
  (separate secure-storage slot from production). The address must
  be https, redirects are not followed, the key lives in platform
  secure storage, trial results never feed the hifz plan or error
  statistics, and a fake model is labelled as such in the UI.
- The privacy inventory in settings lists the trial entries only
  in debug/trial builds. They remain in the local-data registry so
  backups always exclude them and delete-all always removes them
  (address, gate key, and trial device identity).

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
Measured 2026-12-21: the universal debug APK is 181.5 MB, JIT (no
AOT), and signed with a fresh debug key on every CI run at a fixed
versionCode — so it can never install as an update over a previous
build, and trying the next build means uninstalling and losing all
local data (`allowBackup="false"`). Use the release trial APK below
for phone trials instead; the debug workflow stays for quick checks.

### Trial release APK (updateable, GitHub Actions)

`.github/workflows/android-release-apk.yml` builds
`flutter build apk --release --split-per-abi` (AOT) on every push to
`main` (and on manual dispatch) and uploads the per-ABI APKs plus
`SHA256SUMS.txt` as the `isghaa-release-trial-apks` artifact (kept
30 days). It is signed with a **fixed trial key** from Actions
secrets, and `--build-number` is `1000000 + github.run_number`
(split-per-ABI then adds 1000 × ABI index, +2000 for arm64-v8a), so
versionCode grows with every run and each new build installs as an
update over the previous trial build, keeping local data. Never
lower the base; if the workflow file is ever renamed/recreated
(run_number restarts at 1), raise the base above the last shipped
versionCode first.

Expected size (estimate, not yet measured — the first successful
run's summary prints the real sizes, SHA-256 sums, and the signing
certificate fingerprint): the arm64 APK should land around
**25–40 MB**, versus 181.5 MB for the universal debug APK. The
bundled assets are only 8.88 MiB raw (~3 MiB compressed); the debug
bulk was three ABIs of `libflutter.so` (~105 MiB), the JIT
`kernel_blob.bin` (~36 MiB compressed), and the Vulkan validation
layer (~15 MiB), none of which a split AOT release carries.

If any signing secret is missing the workflow **fails in its first
step**, naming the missing secrets. There is no fallback to debug
signing, and the Gradle build enforces the same rule
(`ISGHAA_REQUIRE_RELEASE_SIGNING=1` + missing `key.properties` is a
hard failure). A silently debug-signed "release" would break the
update chain, so red is the correct outcome until setup is done.

#### One-time setup (owner; do this BEFORE pushing the workflow)

1. Generate the trial keystore once, on a trusted machine with a JDK
   (never in git, never in chat). Use long random alphanumeric
   passwords and store them in a password manager:

   ```sh
   keytool -genkeypair -v \
     -keystore isghaa-trial-release.jks \
     -alias isghaa-trial \
     -keyalg RSA -keysize 2048 -validity 10000
   ```

   Keep an offline backup of the `.jks` and its passwords. Losing
   them means no future build can update over installed trial
   builds — testers would have to uninstall (losing local data) to
   move on. This trial key is **not** a store upload key; a later
   store build will carry a different certificate and again require
   an uninstall (export an in-app backup first, restore after).
2. Base64-encode the keystore (single line):

   ```sh
   base64 -w0 isghaa-trial-release.jks > isghaa-trial-release.jks.b64
   ```

   (macOS: `base64 -i isghaa-trial-release.jks -o isghaa-trial-release.jks.b64`.)
3. Add four repository Actions secrets (GitHub repo → Settings →
   Secrets and variables → Actions → New repository secret), or with
   the GitHub CLI (`gh secret set NAME < file` reads the value from
   the file so it never appears in shell history):

   | Secret | Value |
   |---|---|
   | `ISGHAA_RELEASE_KEYSTORE_BASE64` | contents of the `.b64` file |
   | `ISGHAA_RELEASE_STORE_PASSWORD` | keystore password |
   | `ISGHAA_RELEASE_KEY_ALIAS` | `isghaa-trial` (the alias from step 1) |
   | `ISGHAA_RELEASE_KEY_PASSWORD` | key password |

4. Only then push. The push triggers **Android release trial APK**;
   a green run uploads `isghaa-release-trial-apks`. Verify the
   run summary's certificate SHA-256 fingerprint matches the
   previous trial build's — same fingerprint + higher versionCode
   is exactly what makes the update install over the old build.

#### Trying it on a phone

1. Repo **Actions** tab → **Android release trial APK** → latest
   successful run → download **isghaa-release-trial-apks**, unzip.
2. Install `app-arm64-v8a-release.apk` (almost every modern phone;
   `app-armeabi-v7a-release.apk` only for old 32-bit devices,
   `app-x86_64-release.apk` for emulators), allowing install from
   unknown sources when prompted. Optionally check the file against
   `SHA256SUMS.txt` first.
3. Later trial builds install over this one as updates; local data
   (progress, family, settings) is kept.
4. First move from the old **debug** APK: different certificate, so
   Android refuses the update. Export an encrypted backup inside the
   debug install first, uninstall it, install the release trial,
   then restore the backup. That data-loss step happens once, at
   this transition — not on every build as with debug.

Still a sideload trial: no production backend endpoint is baked in
(analysis fails closed), and it is not a store submission.

#### In-app update (trial channel)

Every successful trial build is also published by the same workflow
to the fixed GitHub Release **`trial-latest`** (the only workflow
with `contents: write`): `isghaa-<abi>.apk` per ABI,
`SHA256SUMS.txt`, and `update.json` uploaded **last** so the app
never reads a manifest pointing at missing assets. `update.json`
(schema 1) carries `versionName`, base `buildNumber`, `publishedAt`,
`commit`, and per-asset `abi`/`file`/`size`/`sha256`/`versionCode`
(read from the APK via `aapt`, never assumed)/`url`.

The app (`app/lib/app_update.dart`) checks that manifest on open
(small GET; GitHub sees the device IP, as with content packs) and
shows a dismissible card on Home only when a newer `versionCode`
exists for the device ABI; Settings has a manual «تحقق من التحديث»
button. Download starts only on the user's tap, shows progress, and
the file's size and SHA-256 must match the manifest or it is deleted
with an honest error. Install opens the Android installer via
`FileProvider` (`REQUEST_INSTALL_PACKAGES`); on Android 8+ the user
may first have to allow installs from this app in system settings.
No silent download, no silent install; data is kept because the
certificate is fixed and versionCode grows.

**Store builds must pass `--dart-define=ISGHAA_STORE_BUILD=true`**,
which disables the self-updater entirely (no check, card, or
button), and must remove `REQUEST_INSTALL_PACKAGES` from the store
manifest (Play policy).

- Permissions (main manifest): `RECORD_AUDIO` (recitation, on user
  tap), `INTERNET` (analysis upload + reciter downloads),
  `ACCESS_COARSE_LOCATION`/`ACCESS_FINE_LOCATION` (optional, only on
  the explicit "use my location" tap; coarse is enough for prayer
  times/qibla, fine is declared because some devices return no fix
  without it), `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`,
  `REQUEST_INSTALL_PACKAGES` (trial in-app update only; remove for
  store, see above), and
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
- Signing: release signs with `android/key.properties` when it
  exists (git-ignored along with `*.jks` / `*.keystore`). The trial
  workflow materializes it from Actions secrets (fixed trial key,
  see above); a local build without it falls back to debug keys for
  `flutter run --release` only — **not publishable**, and CI forbids
  that fallback (`ISGHAA_REQUIRE_RELEASE_SIGNING=1`). Before any
  store build the owner must create a separate upload keystore, add
  `key.properties` (`storeFile`, `storePassword`, `keyAlias`,
  `keyPassword`), and keep both out of git.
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
