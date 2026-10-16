# Verification

Results are for the local implementation and the connected ZTE Z2350 running
Android 13 (API 33). The owner confirmed this is a standard non-rooted phone.
No root privileges, framework installation, APK injection or security bypass was
requested/performed. Existing mock-location native service/manager are unchanged.

## Completed host checks

- Baseline `flutter build apk --debug`: passed before feature edits.
- `flutter analyze --no-pub`: clean, no issues on the final feature sources.
- `flutter test --no-pub`: 48 tests passed, including the existing location form,
  navigation/settings/map/stamp-camera tests and new controller/setup/target tests.
- `flutter test test/unit_tests.dart --no-pub`: 40 tests passed. This existing file
  does not match Flutter's default `*_test.dart` discovery, so it was run explicitly.
- Layout tests: 320×700 and 800×1200 portrait layouts passed; existing landscape
  navigation/back-to-portrait regression also passed.
- `git diff --check`: passed.

The initial tests exposed test preference initialization and a test that treated
"Not Active" as "Active"; those were corrected. Compile errors from theme-aware
styles marked const were fixed. Direct Gradle initially used the host JDK 17 and
failed on the existing MapLibre Java 21 source target; reruns use Android Studio's
bundled JDK 21. The app's Java/Kotlin bytecode target is preserved.

## Android test coverage

The instrumented suite runs on the connected phone and uses isolated test media,
test preference names, private cache files and app-owned MediaStore output. It
never imports private gallery photos or changes existing source selections.
Test-created gallery output is deleted after the export test.

Coverage:

- JPEG event date, digitized date, +05:00 and UTC offset formatting.
- Simulated-media metadata and source date preservation.
- Large-image downsampling and EXIF rotation.
- Corrupt image/video failure handling.
- App-private import, selection restoration and failure-atomic replacement.
- Missing private media failure and removal.
- Video red/blue fixture decoding at different playback times and thumbnail restore.
- Root hints never reporting an externally active backend.
- Transformed JPEG gallery export, source-byte preservation, dimensions and
  MediaStore capture date/pending state.

An initial native export assertion found MediaStore DATE_TAKEN was empty.
A second test confirmed this was a missing indexed value, not cursor-column
ordering. The implementation now pairs the simulated event DateTimeOriginal
with OffsetTimeOriginal and subsecond tags, retaining the physical source's
original date separately in provenance. Final rerun results follow below.

## Compatibility matrix

| Device / Android | Context | Result / scope |
| --- | --- | --- |
| ZTE Z2350 / Android 13 | Image/video import, decode, EXIF | Earlier 8-test revision passed; current 12-test run pending |
| Flutter test renderer / portrait 320 and 800 px | Map + Virtual Camera layout/navigation | Passed; platform map/camera represented by existing test placeholders |
| ZTE Z2350 / Android 13, non-rooted | Other apps' camera preview/capture | Unsupported by this build; real camera remains normal |
| Rooted Magisk/KernelSU + LSPosed | Camera1/Camera2 target apps | Not implemented / not tested |
| LSPatch-injected authorized APK | Target camera preview/capture | Not implemented / not tested |
| OEM/stock cameras and social apps | External interception | Not claimed or tested |

## Manual checks still needed

- User interaction with the system Photo Picker, media playback surface and
  sharing chooser on the phone. Native media operations are tested separately.
- The full physical mock-location workflow in another location consumer. Host
  regression tests cover its state/persistence/control logic; no real-location
  consumer behavior is claimed from those tests.
- OEM battery/setup menu steps and revoked-permission return flow.
- Android 8–12 SAF selection and Android 8–9 legacy gallery export.
- Decoder support for the owner's particular large/HDR/rotated videos.

This delivery implements internal simulation. It does not satisfy the original
cross-application camera interception acceptance criteria on a standard non-rooted
phone. See VIRTUAL_CAMERA.md for explicit backend and platform limits.

## Current device test status

The earlier feature revision passed all **8 Android instrumented tests** on the
ZTE Z2350 / Android 13. That historical result does not validate the newer native
capability checks or bound frame-processing service.

The current revision compiles **12 instrumented tests**, including two native
capability checks, one bound-service capture/error-recovery check and one native
installed-app catalog check. Their device
run is pending: wireless ADB repeatedly stalled/disconnected; the latest in-place
installation attempt was stopped after a 90-second timeout. The replacement app has not been confirmed
installed. No app data was cleared, no app was uninstalled and no device reset was
performed. Use in-place `adb install -r` and direct `am instrument -w` when the
wireless transport is available again.

Current host results: **48 app/feature/widget tests + 40 separate existing unit
tests passed**. Native camera registration, external camera replacement and
physical-device GPS consumer behavior are not established by those tests.

## Current build

With Android Studio's bundled JDK 21:

```sh
android/gradlew -p android app:assembleDebug app:assembleDebugAndroidTest
```

Succeeded in **32 seconds** on the final incremental rebuild (245 actionable tasks). Both APKs include the
current native capability checks, bound service and UI changes.

- Debug APK: `/Users/dycoders/Desktop/Learning/relocation/build/app/outputs/apk/debug/app-debug.apk`
- Test APK: `/Users/dycoders/Desktop/Learning/relocation/build/app/outputs/apk/androidTest/debug/app-debug-androidTest.apk`

Package identity, signing configuration and existing mock-location native
implementation are preserved. See [Native camera access](NATIVE_CAMERA_API.md)
for the verified public SDK restrictions and automatic internal fallback.


## Camera startup and UI follow-up checks

The current host suite includes five camera-session lifetime tests (initial
loading, stale initialization cleanup, first-open failure/retry, rapid starts and
tab return, disposal during an open); two target-picker widget tests (native
catalog search/selection persistence and catalog-error/manual fallback); and a
shell test that observes a midway drawer-animation frame and verifies the map's
State identity survives tab transitions. Portrait layout checks still pass at
320 and 800 logical pixels. Analyzer reports no issues; git diff whitespace checks
pass. Camera-session tests use fake controllers and do not establish the phone's
physical-camera first-open behavior. The current Kotlin catalog test compiles but
has not run on the phone.
