# Native camera access and fallback

**Latest implementation update — 2026-10-18:** Optional experimental Android 9 Camera2 session/preview and JPEG/YUV-plane replacement is now implemented, with a separate real Camera2 capture/save test. It is OFF by default and is not a universal CameraX/OEM compatibility claim. See [Camera2 setup and limits](CAMERA2_COMPATIBILITY.md). Older Camera1-only/unsupported observations below describe preceding builds; actual execution results are in [verification](VERIFICATION.md).

**Earlier Camera1 verification — 2026-10-18:** Guest Camera1 helper preview/JPEG capture succeeded and verified the simulated EXIF marker. Relocation Cam preview/capture also succeeded. External target compatibility is still unverified; Camera2/CameraX replacement is unsupported. Earlier failures below are historical. See [complete installation and troubleshooting guide](SETUP_AND_TROUBLESHOOTING.md) and [verification record](VERIFICATION.md).

Current update: the same APK now bundles an optional **Relocation Camera1 module**
and an opt-in Developer Options reset policy. See [embedded module and setup](RELOCATION_CAMERA_MODULE.md).
Older “no external module” observations below describe the preceding build; native
VirtualDeviceManager restrictions remain unchanged. Current Camera2/CameraX
replacement is unsupported; guest/framework behavior still needs verification.

This revision prioritizes checking Android's official native facilities. It does
not register a virtual camera: camera creation is unavailable to this ordinary
public-SDK application. The working path on the connected Android 13 phone is
internal image/video preview and simulated JPEG capture.

## Verified API boundary

The public SDKs were inspected directly with javap:

- Android 36: VirtualDeviceManager exposes virtual-device discovery/listeners;
  VirtualCameraConfig is absent.
- Android 37.2: VirtualDeviceManager additionally exposes the public static
  isVirtualCameraSupported() query; VirtualCameraConfig is still absent, and the
  manager does not expose createVirtualDevice/createVirtualCamera.
- AOSP's Android 16 VirtualCameraConfig source is annotated @SystemApi / @hide.
- AOSP's companion app-streaming guidance restricts the relevant streaming role
  to eligible preinstalled privileged apps. Installing an ordinary APK or granting
  camera permission does not grant the role or CREATE_VIRTUAL_DEVICE.

Android 37.2 was installed locally to verify the public API surface. The app's
compile/target SDK, minimum SDK, package and signing configuration remain intact.
The new public 37.2 support query uses getMethod only on Android API 37+ so that
this app can retain its compile SDK; absent methods are handled. It never enables
reflection access to non-public creation methods or requests hidden-API exemptions.

References:

- [VirtualDeviceManager public API](https://developer.android.com/reference/android/companion/virtual/VirtualDeviceManager)
- [AOSP companion app streaming and access restrictions](https://source.android.com/docs/core/permissions/app-streaming)
- [AOSP VirtualCameraConfig source](https://android.googlesource.com/platform/frameworks/base/+/refs/heads/android16-release/core/java/android/companion/virtual/camera/VirtualCameraConfig.java)

## Implemented behavior

NativeVirtualCameraBackend probes Android version, VirtualDeviceManager service,
publicly visible virtual devices, CREATE_VIRTUAL_DEVICE permission, the streaming
role, and the newer public hardware support query where available. Discovery,
permission or hardware support alone never marks a session active. This build
correctly reports that camera registration is unavailable.

Automatic checks this native capability before restoring media and rechecks when
the user enables the feature. When unavailable, it uses Internal Simulation and
shows the actual fallback reason. Root/LSPosed/LSPatch remain optional capability
boundaries; they are not prerequisites or the primary selection path.

FrameProcessingService is a local, non-exported bound Android service for
app-owned capture work. The bridge binds on an explicit capture, processes a
bounded frame/JPEG off the UI thread, then unbinds. Binding timeout, service loss,
concurrent captures and activity cleanup are handled. It does not run a recurring
feed or foreground service when no native camera context is authorized. The
existing lifecycle-aware image/video preview remains the internal simulator.

Capture snapshots the event clock/playhead, writes simulated-media provenance and
paired EXIF event date/offset/subseconds, and publishes an app-owned JPEG. The
original source bytes remain unchanged. The existing video preview loops; a photo
from video uses the event's playback position. Video recording export is not
implemented.

## Compatibility scope

Official native virtual cameras, where an authorized owner can create them, are
scoped to virtual-device contexts. They do not provide a system-wide override of
the physical camera. Camera2/CameraX/Camera1 compatibility requires testing within
that actual context. This public-SDK build cannot create such a context/camera,
so none of those external-consumer paths is marked supported or tested.

WhatsApp, Instagram, OEM cameras and other third-party camera apps on the default
physical display retain their real camera feed. No signing, app integrity,
permission or framework bypass is performed.

On the connected Android 13 device, public VirtualDeviceManager discovery is
itself unavailable (introduced in API 34); fallback is automatic. Native camera
registration and recording require a separately authorized platform integration
and hardware/context testing, not another app permission toggle.

## UI changes

- Android 12+ splash uses a separate padded vector so Android's circular mask
  does not crop the supplied logo. The pre-Android-12 splash retains its full mark.
- Map actions have no shared background; the coordinate pill is translucent blue
  and individual action buttons retain their own colors. The second row is kept.
- The GPS-stamp card has a wider text area, blue-gray surface and softer corners.
  Preview and saved-photo rendering share layout and style definitions.

## Testing without data clearing

Build the app and instrumentation APK, install both with adb install -r, and invoke
AndroidJUnitRunner directly with am instrument -w. Do not run pm clear, uninstall,
factory reset, framework modification or grant privileged permissions. Test
fixtures use separate test preference names and cache files; test-created gallery
outputs are removed by the tests. Keep app and test APK signing consistent.


## Target picker and physical Cam lifecycle follow-up

`TargetAppCatalog.kt` uses Android PackageManager and the launcher intent to list
user-visible installed apps. The picker searches names/packages and persists
selections. Selected apps remain marked camera replacement unavailable. Selecting
WhatsApp, Snapchat or an OEM camera cannot route fallback frames into that app;
the fallback is Relocation's own simulator. No target apps are launched or modified.

The separate physical GPS-stamp Cam tab still uses the existing camera plugin's
native Android CameraX implementation. CameraSession serializes open/dispose,
invalidates pending opens when the tab or app is hidden, disposes stale controllers,
and allows reopening or retry after failure. Failed initialization disposes the
controller before retrying the same lens with the high resolution preset; maximum
resolution remains the first choice. A device requiring this fallback may produce
a smaller real-camera photo. Startup displays a spinner rather than reporting an
unavailable camera before initialization completes. Lens switching now releases
the old controller before opening the next one.

The stamp-settings drawer slides in/out and excludes hidden input/semantics.
Bottom tabs fade/slide without replacing their IndexedStack children, retaining
map state. Both transitions respect Android's reduced-animation setting. Purple
remains the primary color in light/dark themes, alongside existing map/status
accents. Host regression tests cover camera lifetime races, error/retry, target
selection/search/catalog failure, a midway drawer animation frame, and retained
map state. Real-device first-open behavior still needs confirmation over working ADB.


## Android 9 guest / Virtual Master diagnosis (2026-10-17)

Read-only ADB inspection reached Z2350 Android API 33 and found Virtual Master
package `com.clone.android.dual.space` version 3.2.85 on the host. No separate guest
ADB transport was listed. This does not inspect or establish the guest's root,
framework activation, installed apps or camera forwarding. The owner reports an
Android 9 guest; its API/preview has not been verified through guest access.

This build has no external interception module in either host or guest. Moving it
into a VM does not activate one. Android 9 also lacks the public
VirtualDeviceManager discovery API (introduced in API 34). Native virtual-device
registration and a third-party Android VM are separate mechanisms.

New runtime diagnostics report the Android instance's API/model, camera permission,
and enumerated front/rear/external lenses. Enumeration does not establish preview
or frame replacement. No camera is opened, no root is requested, and no VM data or
settings are changed. The VM setup panel can refresh these checks without losing
media selection or enable settings.

To distinguish guest forwarding failures from absent replacement support:

1. Run Relocation and an authorized camera test app in the same guest. Select
   image/video again inside that guest: importing an APK does not establish access
   to the host app's private media selection or its gallery permissions.
2. Permit the VM to access the host camera and the test app to access the guest
   camera. Verify an ordinary guest-camera preview first.
3. Inspect Relocation's runtime API: Android 9 should report API 28, while the
   physical phone observed here reports API 33.
4. A guest-compatible replacement backend and verified target-process integration
   would still need to be implemented/tested. No such backend is bundled here.

The physical phone's ADB activation does not by itself expose a guest shell or
install a camera backend. Guest-specific connection/setup instructions depend on
the VM product, guest ROM and its documented access mechanisms. Do not reset,
repair, recreate or uninstall the VM to investigate this issue.

Sources: [Virtual Master developer listing](https://play.google.com/store/apps/details?id=com.clone.android.dual.space),
[VirtualDeviceManager API](https://developer.android.com/reference/android/companion/virtual/VirtualDeviceManager).
