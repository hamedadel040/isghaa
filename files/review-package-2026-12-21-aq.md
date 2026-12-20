# Android debug APK run — 2026-12-21 (aq)

## Result

The latest Android debug APK workflow run completed with failure; no
`isghaa-debug-apk` artifact was produced by this run.

- Workflow: Android debug APK
- Run: https://github.com/hamedadel040/isghaa/actions/runs/50692988739
- Head: `e891a20` — “Fix debug manifest cleartext merge for APK build”
- Created: 2026-12-20T23:10:46Z
- Failed job/step: `Build debug APK` / `Build debug APK`
- Gradle failure time in log: 2026-12-20T23:17:11Z

## Diagnosis

Gradle reached `:app:processDebugResources` and Android resource
linking failed:

```text
app.muaalem.muaalem_app-main-36:/drawable-v21/launch_background.xml:4:
error: '#025B4D' is incompatible with attribute drawable (attr) reference.
error: failed linking file resources.
```

Both splash layer-list files used a raw hex color as the value of
`android:drawable`. AAPT requires a drawable/color resource reference
there.

## Build-blocker fix applied locally

Only the resource-linking blocker was changed:

- `app/android/app/src/main/res/values/colors.xml`
  - Added `<color name="launch_background">#025B4D</color>`.
- `app/android/app/src/main/res/drawable/launch_background.xml`
  - Changed `#025B4D` to `@color/launch_background`.
- `app/android/app/src/main/res/drawable-v21/launch_background.xml`
  - Changed `#025B4D` to `@color/launch_background`.

The splash color itself is unchanged.

## Verification

- Parsed all three edited XML files successfully with Python
  `xml.etree.ElementTree`.
- Confirmed the working tree contains only these three modified files.
- No local APK build was claimed: this environment does not provide the
  Android build verification used by the GitHub runner.
- No commit or push was made, per task instruction.

## Next step

Commit and push these three files to `main`. That push will trigger a
new Android debug APK run; only that rerun can confirm whether resource
linking passes and whether any later build blocker exists. If it
succeeds, verify the `isghaa-debug-apk` artifact name and size on the
new run page before reporting a downloadable APK.
