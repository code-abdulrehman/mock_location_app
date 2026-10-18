# Verification

Results are for the local implementation and the connected ZTE Z2350 running
Android 13 (API 33). The owner confirmed this is a standard non-rooted phone.
No root privileges, framework installation, APK injection or security bypass was
requested/performed. The existing mock-location manager is preserved. The service now adds an opt-in
Developer Options reset guard; ordinary location behavior is covered by regressions.

## Completed host checks

- Baseline `flutter build apk --debug`: passed before feature edits.
- `flutter analyze --no-pub`: clean, no issues on the final feature sources.
- `flutter test --no-pub`: 57 tests passed, including the existing location form,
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
| ZTE Z2350 / Android 13 | Image/video import, decode, EXIF | Current 16-test suite passed |
| Flutter test renderer / portrait 320 and 800 px | Map + Virtual Camera layout/navigation | Passed; platform map/camera represented by existing test placeholders |
| ZTE Z2350 / Android 13, non-rooted | Other apps' camera preview/capture | Unsupported by this build; real camera remains normal |
| Compatible Xposed framework in the same Android instance | Camera1 target apps | Embedded Relocation module implemented; activation and replacement not device-verified |
| Any framework | Camera2/CameraX replacement | Unsupported; detection only |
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

This delivery implements internal simulation and an optional embedded Camera1 module.
It does not establish the original
cross-application camera interception acceptance criteria on a standard non-rooted
phone. See VIRTUAL_CAMERA.md for explicit backend and platform limits.

## Current device test status

An earlier revision passed **8 Android instrumented tests** on ZTE Z2350 / API 33.
The current revision passed **all 16 tests** on the physical phone after a
checksum-verified Wi-Fi transfer and in-place update. Runtime was 2.974 seconds.
This validates the native media/policy/provider tests, not framework interception.

Latest host results: **57 app/feature/widget tests + 40 separate existing unit
tests passed**. Native camera registration, external camera replacement and
physical-device GPS consumer behavior are not established by host tests.

## Current build

With Android Studio's bundled JDK 21:

```sh
android/gradlew -p android app:assembleDebug app:assembleDebugAndroidTest
```

Succeeded in **19 seconds** on the final incremental rebuild (245 actionable tasks). Both APKs include the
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


## Embedded Relocation module and consent reset — current follow-up

The existing APK now contains an optional Xposed-compatible Camera1 module, a
caller-UID checked media provider, explicit target allowlist and a native Camera1
module test. A separate VCAM application is not used. Camera2/CameraX replacement
and recording output are unsupported. Framework presence and preview submission
are distinguished from actual target compatibility; no social/OEM app is verified.
See [module setup and limits](RELOCATION_CAMERA_MODULE.md).

Guest UI inspection showed Android 9 / API 28, Relocation installed, and Virtual
Master camera forwarding enabled. This does not establish a loaded Xposed
framework. Host ADB cannot directly address the guest PackageManager. Importing
Relocation alone cannot provide framework activation or newer native APIs.

The default-OFF Settings toggle permits reset on Developer Options ON→OFF.
Regression tests cover opt-out, a pending real-GPS fix, rejection of mock fixes,
and opting out while a fix is pending. The physical Developer Options setting was
not toggled during testing; doing so would interrupt ADB and existing mock setup.

Latest host checks: **57 default-discovered Flutter tests + 40 separate existing
unit tests passed**; analyzer reports no issues; whitespace checks pass. All
**16 native tests passed on the physical phone**. New native tests cover caller
ownership/allowlist, NV21 conversion and reset transition policy. The reset-only Flutter suite was
also rerun after the final lint fix: all five cases passed.
The final Android debug and instrumentation build succeeded in 19 seconds using
JDK 21. The APK already being transferred is the preceding 21-second build; the
only subsequent source difference adds braces around two existing guard returns.
Both builds contain the same implemented behavior.

The APK was transferred over the owner's chosen Wi-Fi connection using a
resumable, phone-restricted temporary sender. Both compressed remainder and full
APK SHA-256 matched. The physical host update and test APK installed successfully
with replacement enabled. The guest reopened Relocation with the new Camera1 module option and module-test
button; its prior selected image persisted. Framework activation and actual replacement remain unverified. No
uninstall, app-data clearing, VM reset or framework/root installation was performed.
Temporary transfer servers have closed.


Guest update observation: the new **Relocation module · Camera1** method and
**Test Relocation Camera1 module** button are visible inside Virtual Master.
The previously selected image remains available. During the first module-test
attempt the foreground screen changed to the ordinary stamped Camera tab; that
screen is not evidence of a loaded interception module. The selected guest Camera target subsequently reported **No recent target
handshake**. A controlled module-helper retest and compatible framework scope
are needed before claiming activation or replacement success.


## Controlled Virtual Master module test — 2026-10-17

After the owner stopped touching the phone, the guest's **Test Relocation Camera1
module** button successfully opened `Camera1TestActivity`. It reported:

> Relocation module NOT loaded in this process.

This is a direct negative result from `ModuleProbe.active()` in the guest
Relocation process. The helper correctly did not open the physical camera. It
establishes that the current installation is not hooked in this process; it does
not establish whether a framework is absent, disabled or incorrectly scoped.
Camera1 interception/rendering/capture remain unverified, and the observed real
camera in the guest target is not a successful simulated feed.

The viewed Virtual Master VM settings contained no root/framework activation
control. Camera forwarding was already enabled in the earlier inspection.
No framework, root package, system modifications or VM reset were installed.
The target allowlist alone cannot load an Xposed module. A working compatible
framework in this same guest must load Relocation, with Relocation scoped for
the helper and each authorized target scoped for replacement. Selecting an app
in Relocation is only the second allowlist, not framework activation.

Evidence: `build/reports/virtualcamera/vm-module-not-loaded.png` (local artifact).
Existing 97 host and 16 physical-device test results remain valid for their stated
scope; no source changes were made during this controlled diagnostic turn.


## Cam-tab shared source and VM setup — 2026-10-18

The Cam tab now shares VirtualCameraController with the Virtual Camera tab.
Toggle ON selects the virtual source locally, independently of external framework
availability. Physical-camera startup is stopped/guarded; missing virtual media
fails closed. Capture decodes the selected image/current video frame, burns the
simulated label and existing GPS stamp, then writes JPEG EXIF with actual event
time/source provenance through the existing gallery path. Retry keeps the same
event metadata. The capture-review buttons now wrap instead of overflowing.

Final host checks: **59 default-discovered Flutter tests + 40 separate existing
unit tests passed**; analyzer clean; whitespace check clean. The two new widget
regressions verify shared-controller/ON/OFF/missing-source behavior, stamped frame
capture and metadata preservation across save retry. The final Android debug and
instrumentation build succeeded in **18 seconds** with JDK 21. On the physical
Z2350/API 33, the same 16 native media/capability/security/policy tests passed in
**3.605 seconds** after the checksum-verified in-place update. Video widget
playback and the new complete stamped-photo EXIF path still need device checks;
the earlier native frame/metadata tests cover their individual components.

The final APK was reconstructed byte-for-byte from unchanged previous ZIP
payloads and a 21,329,151-byte compressed transport file. Whole-APK SHA-256 matched
the local final build before installation. The physical update succeeded and
Virtual Master's import record reported Relocation imported successfully.
No package was uninstalled or app data cleared.

At the owner's subsequent request, guest framework setup is being attempted.
Importing the official Magisk release through Virtual Master's own UI displayed
an explicit guest-restart prompt. After restart, the VM supplied its bundled
Magisk runtime/manager **25200 (6066b5cf, debug)**, not the downloaded manager's
30.7 version. Zygisk was initially No; its setting was enabled. The first official
LSPosed v1.9.2/7024 Zygisk archive installation failed with a generic log before
customize.sh's detailed messages. Magisk's reboot left the guest core-process
warning/Restarting state; Virtual Master's own VM Settings → Restart VM recovered
the guest launcher. No Reset/Repair/Restore was used. Framework activation is not
yet established by these observations. The physical host was not rooted.


Follow-up: after Virtual Master's clean guest restart, Magisk Home reported
**Zygisk: Yes**. The LSPosed retry completed with **Done**, after verifying SDK 28,
Magisk 25200, arm64 and module archive entries. Another guest core-process
warning/Restarting state was observed after completion; the outer VM Settings →
Restart VM recovered the guest launcher again. Framework activation and scope
are still being checked, and external camera replacement is not yet verified.
The standalone manager from the same archive was submitted to the guest import
flow. On-screen navigation changed during the remote steps, so a coordinated
scope/test pass is pending; manager import completion has not yet been confirmed.


### 2026-10-18 — visible labels and automatic-mode status

- Removed the SIMULATED preview chips from Virtual Camera and Cam. Removed the
  pixel watermark from the native frame path; generated JPEG EXIF continues to
  identify simulation and preserve capture-event time and source-date provenance.
- Top badge now reflects the selected method (Automatic detection / module /
  internal), independently of backend availability. Native/hook Active requires
  ON, valid selection and no media error. A helper feed in Relocation is reported
  separately from external target activation. Selected-target cards use natural
  height for long package names and status text; returning refreshes diagnostics.
- `flutter analyze --no-pub`: clean. `flutter test --no-pub`: 61 passed.
  `flutter test test/unit_tests.dart --no-pub`: 40 passed (101 total host tests).
- Gradle assembleDebug + assembleDebugAndroidTest: successful, 41 seconds.
  APK: `build/app/outputs/apk/debug/app-debug.apk` (212,111,439 bytes), SHA-256
  `41c58867fd419acb7d88ce277a739e383945c17342e22e3b0d97e2154bd422b0`.
- Physical host update installed with `pm install -r` (Success), without clearing
  app data. Native instrumentation: OK (16 tests), 3.488 seconds. The test APK
  contains the unchanged native test suite from the prior build.
- VM LSPosed manager now confirmed installed: Relocation enabled, VCAM disabled.
  Found System Framework, Magisk and GpsCamera selected as scopes; deselected
  System Framework and Magisk to keep interception confined to camera test apps.
  External preview/capture verification remains pending below.
- After showing system apps in the LSPosed scope list, Camera
  (`com.android.camera2`, 2.0.002) was already checked alongside GpsCamera.
  Therefore scope alone does not establish why the target feed is absent;
  app allowlist and actual camera API/preview still need verification.
