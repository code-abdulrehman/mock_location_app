# Relocation embedded Camera1 module and Developer Options reset

**Latest implementation update — 2026-10-18:** Optional experimental Android 9 Camera2 session/preview and JPEG/YUV-plane replacement is now implemented, with a separate real Camera2 capture/save test. It is OFF by default and is not a universal CameraX/OEM compatibility claim. See [Camera2 setup and limits](CAMERA2_COMPATIBILITY.md). Older Camera1-only/unsupported observations below describe preceding builds; actual execution results are in [verification](VERIFICATION.md).

**Earlier Camera1 verification — 2026-10-18:** Guest Camera1 helper preview/JPEG capture succeeded and verified the simulated EXIF marker. Relocation Cam preview/capture also succeeded. External target compatibility is still unverified; Camera2/CameraX replacement is unsupported. Earlier failures below are historical. See [complete installation and troubleshooting guide](SETUP_AND_TROUBLESHOOTING.md) and [verification record](VERIFICATION.md).

Relocation now includes an optional legacy Xposed-compatible Camera1 module in
its existing APK/package. A separate VCAM application is not used. The ordinary
non-root app and internal simulator continue to work without Xposed classes.
The Android 9 guest helper has been verified; that result does not establish
compatibility with other VMs, social apps, stock cameras or Camera2/CameraX.

## Historical guest blocker — 2026-10-17 (resolved for the helper on October 18)

The controlled Camera1 helper test inside the current Virtual Master Android 9
installation reports **Relocation module NOT loaded in this process**. Merely
importing/updating Relocation and selecting Camera in Target Applications does
not activate the module. The current guest therefore has no verified external
replacement. Framework presence/enablement/scope must be resolved before testing
the Camera1 implementation; the helper result does not distinguish those causes.

## Scope and activation

A working compatible framework must already exist in the Android instance where
Relocation and the target run. Importing an APK into Virtual Master does not
install that framework. Guest framework/root capabilities are separate from the
physical phone. This implementation does not root, unlock, flash, install a
framework, patch target APKs or bypass signing/integrity checks.

1. Update the existing Relocation installation in the guest with this APK; keep
   its data. In the guest framework manager enable **Relocation** and scope
   **Relocation** for its Camera1 module test. Add only authorized target apps to
   framework scope. Restart those app processes as required by the framework.
2. In Relocation select image/video again inside the guest and turn Virtual
   Camera ON. Choose Automatic or **Relocation module · Camera1**.
3. Select target packages in **Target Applications** too. Framework scope and
   Relocation's own allowlist are both necessary. No target is auto-approved.
4. Run **Test Relocation Camera1 module**. It refuses to open a camera if the
   module was not actually loaded into Relocation's process. The test consumes
   the same Camera1 hooks as external targets; it validates the simulated marker
   in a returned JPEG. It does not save photos automatically.
5. Reopen a selected Camera1 target's camera. Status becomes Active only after
   a recent target report of submitted preview frames or a generated capture.
   Verify the actual preview and photo; reports are not app-attestation proofs.

If no compatible framework loads the module, Automatic keeps internal simulation.
Native VirtualDeviceManager creation is still restricted and is not used by this
Camera1 integration. Android 9/API 28 does not gain newer Android APIs through a VM.

## Implemented Camera1 path

- SurfaceHolder/SurfaceTexture preview redirection, bounded image decode, crop,
  EXIF orientation, user rotation and optional front-camera mirroring.
- Selected video decoded on a worker using a monotonic playback clock and loop
  setting; synthetic frames are bounded to ten frames/second. No microphone hook.
- NV21 preview callbacks driven by the simulated clock, including one-shot and
  caller-buffer modes. Physical preview buffers are not forwarded while hooked.
- JPEG requests may also register auxiliary RAW/postview callbacks. RAW receives
  the unavailable/null notification; bounded NV21 postview is derived from the
  simulated JPEG when dimensions permit. This is not RAW sensor output.
- JPEG callback replacement snapshots capture-event time/playhead. JPEG EXIF
  marks simulated provenance and keeps the original image date separately.
  Source/gallery originals are read-only. Target apps may strip/rewrite metadata.
- Session stop/release cleanup and live OFF checks. OFF stops synthetic processing
  and attempts to restore original Camera1 surfaces/callbacks. If the target cannot
  resume, close/reopen its camera. Enabling requires reopening the target camera.
- Missing/corrupt media and decoder failures report failure rather than Active.
  Recent reports expire after five seconds; the UI refreshes while visible/ON.

Camera2/CameraX, actual RAW/DNG output, non-NV21 callbacks, video recording output,
exact requested capture-size negotiation and universal OEM/social compatibility
are unsupported. Camera2/CameraX calls remain normal and are reported unsupported.
JPEG output is bounded to the source decode size, not the physical camera's full
sensor resolution. Performance and interception behavior require guest/framework
hardware tests. A successful host build does not establish those results.

## Media bridge and consent

`HookConfigProvider` is exported only to permit scoped cross-app descriptor IPC.
It verifies the Binder caller's actual package ownership and the explicit native
allowlist; a caller cannot gain access by claiming another package name. Reads
also require Virtual Camera ON. Only the selected app-private source can be
opened, read-only, with canonical-path validation. There is no public-storage
fallback, general gallery/file access, arbitrary query/write endpoint or root
request. Reports accept a fixed phase vocabulary and no private paths/errors.
The implementation trusts the guest OS's Binder/UID isolation.

`ModuleProbe.active()` is replaced only by a loaded framework module. Root-manager
or Xposed-class visibility alone does not indicate activation. The module API is
compile-only and is not bundled as fake framework classes in the normal APK.

## Developer Options reset toggle

**Settings → Location → Reset when Developer Options turn off** defaults OFF.

- OFF: the app does not auto-reset the saved selection. Android may independently
  revoke mock-provider permission when Developer Options is disabled.
- ON: a ContentObserver in the existing app/service process observes an ON→OFF
  transition, stops injection/service, and records a pending reset. Stale queued
  start/update requests cannot restart injection while reset is pending.
- On launch/settings return, Flutter stops its movement/publisher state and asks
  for a real fix. A mock-marked or missing fix is rejected. Coordinates persist
  before acknowledging completion. Without a real fix, injection stays stopped
  and reset stays pending; no zero/fabricated location is substituted.
- Turning consent OFF clears pending reset and preserves the selected coordinate.
  Monitoring is refused if the guest/OEM settings provider cannot be observed.
- While no app/service process exists, no observer can run. A persisted previous
  state detects a still-OFF setting on next launch; an OFF→ON cycle entirely
  during process absence cannot be reconstructed. No always-running service or
  extra privileged permission is introduced.

Existing manual Reset location behavior is preserved. The policy follows the
Developer Options state of the Android instance running Relocation (guest inside
a VM, host for a host installation).

## Reference and attribution

The Camera1 interception design was informed by the reviewed MIT-licensed
[Yaahua/vcam](https://github.com/Yaahua/vcam) reference. The new scoped provider,
worker rendering/callback pipeline and Relocation integration are implemented in
this project. Its reference license is included in
`android/app/src/main/assets/notices/vcam-MIT.txt`. No CamSwap GPL source or
separate VCAM application is linked. The official Xposed API 82 is compile-only.

Sources: [Xposed load-package API](https://api.xposed.info/reference/de/robv/android/xposed/IXposedHookLoadPackage.html),
[LSPosed scope](https://github.com/LSPosed/LSPosed/wiki/Module-Scope).


## Cam tab now uses the selected internal source — 2026-10-18

HomeShell owns one VirtualCameraController shared by Virtual Camera and Cam.
When the toggle is ON, Cam releases the physical camera and shows the selected
image/video, even if the optional external framework is unavailable. Missing
media fails closed instead of showing a physical feed. Video decoding stops when
the tab is hidden, the app is backgrounded or the switch is OFF. OFF restores the
ordinary physical-camera path. The stamp controls and mock-location state remain.

Usage: in **Virtual Camera**, select image/video and turn the switch ON, then open
**Cam**. The Virtual Camera switch and status identify the selected source. Capture renders the selected
image or the current video playback frame, applies the existing GPS stamp, and
exports a JPEG through the existing gallery flow. Rotation and mirroring match
the virtual preview. Preview and exported pixels have no simulated-label overlay. EXIF still identifies app-generated simulated media and preserves source-date provenance.
Capture-event time is frozen before decoding/stamping; EXIF, timezone offset and
MediaStore timestamps use that event. Source original date is retained separately
in provenance. Save retry preserves this event and the composed pixels.

This app-local integration does not need Xposed and does not establish any
external Camera1 hook success. To restore the physical Cam preview turn the
Virtual Camera switch OFF.

## Framework packaging and ADB boundary

The APK contains Relocation's **module**, not a working framework runtime. Bundling
Xposed API classes would not give an ordinary process the ability to hook other
apps. The API dependency is deliberately compile-only.

A compatible framework must run **inside the same guest**. A manager APK installed
with ADB is a control UI; it does not alone install/activate its framework runtime.
The official LSPosed instructions require a compatible rooted environment and
Magisk module installation; compatibility with this Virtual Master guest is not
verified: https://github.com/LSPosed/LSPosed/wiki/How-to-use-it .

`adb -s <physical-phone-serial> install ...` installs on the physical host, not
inside Virtual Master. A guest must expose a separate authorized ADB endpoint
before `adb -s <guest-serial> ...` can target it. See
https://developer.android.com/tools/adb . Importing APKs through Virtual Master's
normal UI can install guest apps, but does not itself activate framework hooks.

For a guest with an already-working compatible framework: enable **Relocation**,
scope **Relocation** for the helper plus the authorized Camera1 target, restart
those processes as required, enable the same target in Relocation, and run
**Test Relocation Camera1 module**. Do not continue to claim replacement if it
still says NOT loaded. No framework/root installer, guest/host boot modifications,
target APK patching or data-clearing operations were performed by this update.


## Virtual Master 3.2.85 / Android 9 setup discovered on device

The owner explicitly requested guest framework setup on 2026-10-18. Importing
Magisk's official release APK through Virtual Master's **Import → folder →
Import Files** triggered Virtual Master's own guest-restart prompt. The guest
then used Virtual Master's bundled Magisk **25200**. This was a guest-only
operation, not an installation or root/boot modification on the physical phone.
An additional **Magisk Enabled** toggle appeared in VM Settings after import.

In guest Magisk → Settings, enable **Zygisk** and use Virtual Master's outer
**VM Settings → Restart VM**. The first in-guest Magisk Reboot left a guest
core-process warning/Restarting state; the outer Restart VM recovered it without
Reset/Repair/Restore or clearing app data. After the clean restart, Magisk Home
reported **Zygisk: Yes**.

Import the official **LSPosed-v1.9.2-7024-zygisk-release.zip** as an ordinary file;
Virtual Master places it under **Imports/Files** in guest storage. In guest
Magisk → Modules → Install from storage → Pixel 4 (guest storage label) →
Imports → Files, select the archive. The attempt before a clean Zygisk boot
failed generically. After Zygisk reported Yes, the installer verified SDK 28,
Magisk 25200, arm64, archive entries and reported **Done**. Installer success
still does not prove that the framework loaded on boot.

Restart from Virtual Master's outer settings again. If a manager launcher is
needed, `manager.apk` is inside that same official LSPosed archive; install it
inside the guest via the normal import flow. Enable Relocation in LSPosed and
scope Relocation plus the specifically authorized Camera1 target. Also enable
that target in Relocation's own Target Applications list. Restart the selected
processes and test the Camera1 helper before claiming any replacement success.

Current activation/scoping/device-preview results are recorded in VERIFICATION.md.
Do not import the unused legacy Xposed Installer in addition to an already
working LSPosed setup. Do not update/patch the physical phone's boot image.

Official sources:
- https://github.com/topjohnwu/Magisk/releases/tag/v30.7
- https://github.com/LSPosed/LSPosed/releases/tag/v1.9.2
- https://github.com/LSPosed/LSPosed/wiki/How-to-use-it
