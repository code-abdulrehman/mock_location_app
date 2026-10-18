# Virtual Camera implementation

**Latest implementation update — 2026-10-18:** Optional experimental Android 9 Camera2 session/preview and JPEG/YUV-plane replacement is now implemented, with a separate real Camera2 capture/save test. It is OFF by default and is not a universal CameraX/OEM compatibility claim. See [Camera2 setup and limits](CAMERA2_COMPATIBILITY.md). Older Camera1-only/unsupported observations below describe preceding builds; actual execution results are in [verification](VERIFICATION.md).

**Earlier Camera1 verification — 2026-10-18:** Guest Camera1 helper preview/JPEG capture succeeded and verified the simulated EXIF marker. Relocation Cam preview/capture also succeeded. External target compatibility is still unverified; Camera2/CameraX replacement is unsupported. Earlier failures below are historical. See [complete installation and troubleshooting guide](SETUP_AND_TROUBLESHOOTING.md) and [verification record](VERIFICATION.md).

Current update: the same APK now bundles an optional **Relocation Camera1 module**
and an opt-in Developer Options reset policy. See [embedded module and setup](RELOCATION_CAMERA_MODULE.md).
Older “no external module” observations below describe the preceding build; native
VirtualDeviceManager restrictions remain unchanged. Current Camera2/CameraX
replacement is unsupported; guest/framework behavior still needs verification.

This is an extension of the existing Flutter Android app, not a new application.
The internal simulator is implemented. See [native API investigation and fallback](NATIVE_CAMERA_API.md) for the newer native-first capability checks and bound capture service. External Camera1/Camera2 interception is
**not implemented in this build**. LSPosed/LSPatch adapters are availability
boundaries that return an explicit unsupported/setup status, not working hooks.
Do not interpret enabling the switch or installing a root manager as proof of
external camera replacement.

## Project inventory and preservation

- Flutter UI, Provider/ChangeNotifier, shared_preferences, Material 3; existing
  maplibre_gl map, camera GPS-stamp camera, native Kotlin location platform channel.
- Existing package/namespace: `com.relocation.app`; minimum Android API 26.
- Existing AGP 9.1.0, Kotlin 2.4.0, Java 17 app compilation targets and signing configuration retained.
  Gradle is run using Android Studio’s bundled JDK 21 because the existing
  MapLibre dependency compiles Java 21 source.
- MockLocationManager, MockLocationService, location permissions, location channel,
  movement algorithms, map provider and location settings are unchanged.
- Navigation: Map (existing mock location controls), Virtual Camera, Cam (existing
  GPS-stamp camera), Settings. The separate Override navigation item and Selected Location map label are removed.
  The old LocationScreen file remains unreachable from production navigation and
  is used by the existing location-form regression tests.
- Map header coordinates stay visible when collapsed; the vehicle/search second
  row retains its controls. Recenter, clipboard copy and movement controls remain.
- Original user SVG remains unchanged; purple derivatives in assets/branding
  include SVG, PNG, WebP and ICO. Android density icons, launch splash, onboarding
  and Settings use the supplied mark.
- No worktree was created. Pre-existing Gradle lint configuration was retained.

## Architecture and modified files

`lib/feature/virtualcamera/virtual_camera_controller.dart` owns persistent
configuration, media selection state, error recovery and backend capability
boundaries. `virtual_camera_screen.dart` owns lifecycle-aware presentation and
video playback. `target_app_screen.dart` loads native launchable-app discovery,
filters by app name/package, and stores explicitly selected or manually entered
packages. These records do not activate camera replacement. The native catalog
uses a launcher-intent visibility query, without QUERY_ALL_PACKAGES or privileges.
The internal simulator remains the supported fallback inside Relocation.

Kotlin in `android/app/src/main/kotlin/com/relocation/app/virtualcamera/` handles
Android operations behind a separate `com.relocation.app/virtual_camera` channel:

- VirtualCameraBridge: picker result routing, background work, capture/export/share.
- MediaSelectionManager: bounded app-private copy, validation, atomic replacement,
  durable selection and video thumbnail. A failed import retains the old source.
- VirtualFrameProvider: sampled image decoding with EXIF orientation, video-frame
  extraction at the requested playback position; owned bitmaps are recycled.
- CaptureOutputProcessor: transformed JPEG generation and atomic MediaStore publication.
- CaptureMetadataWriter: capture-event JPEG EXIF and source provenance.
- CameraCapabilityDetector: visible manager/filesystem hints, Android version and
  Developer Options. Root is not requested and is explicitly unverified. Manager
  visibility and su paths never establish backend readiness.

MainActivity only adds the new bridge and forwards its picker result/cleanup.
Existing location and gallery channels are preserved. The only new runtime
libraries are Flutter video_player and AndroidX ExifInterface. Android test
runner/JUnit are test-only dependencies. pubspec.yaml adds branding assets.

`lib/screens/setup_screen.dart` gates HomeShell on verified Android grants.
`main.dart`, HomeShell, map and Settings integrate onboarding/navigation/UI.
Launcher density PNGs, splash vector/themes and assets/branding contain branding.
Flutter tests cover the new controller, setup, targets and existing navigation.
Android instrumented tests cover decoding, import, persistence and EXIF.

## Usage

1. Install the debug APK over the existing app using the same signing key.
2. Expand onboarding steps and grant location, camera and notifications. Enable
   Developer Options, select Relocation as mock location app, and exempt it from
   battery optimization. The app rechecks actual state when returning from Settings.
   Camera is required by onboarding for the existing real-camera feature; media
   simulation itself does not need the physical camera.
3. Open Virtual Camera. Select Image or Select Video using the system picker
   (Android 13+) or Storage Access Framework (Android 8–12).
4. Choose Automatic Detection or Internal Simulation and enable the switch.
5. View the selected image or looping video. Mirror and rotation affect both the
   preview and generated capture. The source aspect ratio is retained.
6. Press Capture simulated photo to generate a JPEG in Pictures/Relocation, then
   Share capture. A video capture uses the playback position at the capture event.
7. Disable to stop playback; leaving the tab or backgrounding releases video
   resources. Reopening a video session starts from the beginning.
8. Target Applications allows saving/removing authorized package names. Saved
   targets are setup records only; this build never activates external hooks.

All onboarding requirements must pass before the app shell opens, as requested.
If a permission is permanently denied, Enable opens app settings. Battery menus
vary by manufacturer; choose All apps → Relocation → Don't optimize. A settings
screen visit alone never marks the step complete. No rooting is performed.

## Capture-event metadata

The Capture button snapshots the device clock and video playhead immediately,
before pausing playback or queuing decoding. The native bridge uses that event
epoch in the device local timezone (and defaults to ZonedDateTime.now() for
native callers that omit it).
New JPEG DateTime and DateTimeDigitized use `yyyy:MM:dd HH:mm:ss`; OffsetTime and
OffsetTimeDigitized use an EXIF-compatible `+HH:MM`/`-HH:MM`, including `+00:00`.
Software, ImageDescription and UserComment identify virtual/simulated generation.
The output DateTimeOriginal/OffsetTimeOriginal identify creation of this
explicitly simulated JPEG, allowing MediaStore to index its event time.
Source DateTimeOriginal is preserved separately in ImageDescription and in the
unchanged private source; it is never represented as a new physical capture. The durable private source copy is
also retained without altering original bytes. Orientation is normalized after
rotation/mirroring; dimensions reflect the output.

MediaStore DATE_TAKEN is derived from the paired event EXIF date/offset and
subsecond tags. Insert values also request capture epoch milliseconds; date
added/modified use epoch seconds but are platform-managed on modern Android. Android 10+ exports stay pending until writes complete and
failed rows are deleted. The temporary JPEG last-modified time is consistent with
the event. Filesystem creation time and external apps' metadata retention are
outside app control. No GPS is attached. The optional simulated GPS feature is
not implemented. Audio/video recording export and MP4 creation-time muxing are
not implemented, so no MP4 metadata injection is claimed.

## Reference review and license boundaries

Both repositories were cloned outside the working project:

- `/Users/dycoders/Desktop/Learning/vcam-reference`:
  https://github.com/Yaahua/vcam,
  revision `aa23a684767cfffe01b4bc964fd855024f781275`, MIT,
  copyright 2021 w2016561536.
- `/Users/dycoders/Desktop/Learning/camswap-reference`:
  https://github.com/zensu357/Android-CamSwap-OpenSource,
  revision `ba6653882289a954d5ec7a0715128c7662d49867`, GPL-3.0.

No source code from either repository was copied or linked into Relocation.
Consequently this change does not relicense the app or import the references'
Gradle/Compose/native-audio stacks. Consult their license files before future
code reuse; preserve all applicable notices and distribution obligations.

Reviewed Yaahua README.md, README_en.md, LICENSE, PITFALL_LOG.md,
docs/DEVELOPMENT_LOG.md, module inventory and relevant interception/IPC/media
sources. HookMain dispatches interception; Camera1Handler intercepts preview
surfaces/callbacks and photo callbacks; Camera2SessionHook handles session
surfaces. VideoProvider/IpcContract/ConfigManager provide cross-process media and
configuration. Surface playback and VideoToFrames are separate paths. Notably,
MediaCodecYuvDecoder.java at this revision is a **stub**, not a usable YUV decoder.
PITFALL_LOG records missing configuration notifications, absolute path matching,
and player restarts that can accidentally ignore OFF; these informed lifecycle
and status separation here.

Reviewed CamSwap README/LICENSE, module descriptors, HookMain target filtering,
Camera1/Camera2 handler inventory, decoder/relay and configuration interfaces.
CamSwap targets libxposed API 101 and uses a native-audio stack plus separate
configuration/storage conventions. It is not a drop-in library for this Flutter
app. Compatibility claims in either README are not verified compatibility results
for Relocation.

## LSPosed and LSPatch setup boundaries

Relocation currently has no Xposed entry point, injected module, scoped IPC
provider or target-process heartbeat. You cannot enable this APK as a working
LSPosed/LSPatch camera module. Only Automatic/Internal Simulation are selectable in the UI. Previously saved
unavailable methods migrate to Internal Simulation; external integration is
explained separately.

For a future compatible integration, LSPosed requires an installed working
framework on a compatible rooted device, an installed module, explicit per-target
scope, force-stop/restart and Camera1/Camera2 preview/capture tests. Root/Magisk/
KernelSU alone are insufficient. OEM cameras must be assessed individually.

LSPatch is app-specific APK injection, not an Android Developer Options camera
permission or a universal override. An authorized test APK must permit module
injection and installation under the resulting signature. This app does not
patch/re-sign APKs or bypass signing, attestation, integrity, liveness or identity
checks. Compatibility must be confirmed in each target process.

## Limits and remaining work

- External Camera1/Camera2 preview/capture replacement, per-target activation,
  framework heartbeat and privileged consent are not implemented.
- No universal third-party/OEM camera compatibility is claimed.
- Imports are limited to 512 MB. Image decoding is sampled to a maximum dimension
  of 1920 pixels, often smaller due to power-of-two sampling. Video extraction is
  bounded to a 1920 × 1920 box; codec support is device-specific.
- No requested YUV/NV21 frame format, target frame rate/resolution negotiation,
  video recording export, fit/fill settings, or simulated GPS metadata yet.
- The video simulator is silent. OFF/hidden/background releases its player;
  restoring a session restarts playback rather than preserving playhead position.
- Root/framework hints can be hidden or absent; the UI explicitly says unverified.
- Android 8–9 gallery export requires legacy storage permission, included as
  a conditional onboarding step; Android 10+ MediaStore export needs no storage grant.
- Original source date/timezone and other source metadata remain in the private
  source. The source date is also copied into output provenance; generated
  JPEG timestamp tags describe the new simulated event.
- Existing Flutter/AGP deprecated Kotlin/DSL options remain to preserve the build;
  migrating the whole dependency stack is outside this feature change.

## Verification commands

```
flutter analyze --no-pub
flutter test --no-pub
flutter test test/unit_tests.dart --no-pub
flutter build apk --debug --no-pub
cd android
JAVA_HOME='/Applications/Android Studio.app/Contents/jbr/Contents/Home' ./gradlew app:connectedDebugAndroidTest
```

See VERIFICATION.md for executed results and the device matrix.

## Platform references

- [Android Photo Picker](https://developer.android.com/training/data-storage/shared/photo-picker)
- [AndroidX ExifInterface](https://developer.android.com/reference/androidx/exifinterface/media/ExifInterface)
- [MediaMetadataRetriever](https://developer.android.com/reference/android/media/MediaMetadataRetriever)
- [MediaMuxer](https://developer.android.com/reference/android/media/MediaMuxer): a future recording backend would need extractor/codec/muxer sample-timing work. The public API exposes orientation/location controls; it does not expose a general MP4 creation-time metadata setter. Container metadata therefore requires a separately validated muxing approach, and is not implemented here.

MediaStore date-indexing reference: [MediaColumns.DATE_TAKEN](https://developer.android.com/reference/android/provider/MediaStore.MediaColumns#DATE_TAKEN).
