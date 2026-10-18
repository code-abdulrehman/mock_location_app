# Camera2 aur selected custom apps — experimental setup

Updated: 18 October 2026. This is an optional **Xposed/LSPosed guest module backend**,
not public VirtualDeviceManager registration or a non-root system-wide override.
Camera1 remains the default. No separate VCAM APK or new dependency is required.

## Kya add hua hai

- Android 9/API28 ke standard Camera2 sessions: legacy output list,
  OutputConfiguration list, aur SessionConfiguration.
- Preview surfaces aur CaptureRequest targets ek hi mapping use karte hain.
  Physical preview goes to a bounded, drained YUV sink; selected media renders
  to the target's original standard preview surface.
- JPEG aur YUV_420_888 ImageReader consumers receive selected-media plane bytes.
  Android still owns the real Image, timestamps, capture results, callbacks and
  close lifecycle. Replacement planes use direct, read-only buffers with explicit
  row/pixel strides. Closing an Image clears its replacement-plane records.
- JPEG bytes contain new capture-event date/time/offset and simulated provenance.
  The original source date stays separately in provenance; source files are read-only.
- CameraX implementations using these Camera2/plane paths may benefit. CameraX
  compatibility is **not verified merely because the switch is ON**.
- Separate real Camera2 test: preview, capture received JPEG, explicitly save that
  received JPEG to Gallery. It does not regenerate the source and call that a test.

## Exact setup — Virtual Master Android 9

1. Build/install the latest Relocation APK on the host. `flutter run` alone updates
   the physical host app; it does **not** update an imported guest copy.
2. Guest mein **Add Apps → Relocation → Import** use karein, ya latest APK import
   karein. Existing package ko update karein; uninstall/data clear ki zaroorat nahi.
3. In the guest's compatible LSPosed setup, enable **Relocation**. Scope only the
   apps you own or are authorized to test. Do not scope unrelated system processes.
4. After a module update, restart the guest so processes load the new code. Existing
   native `Camera capture diagnostics` includes an engine revision for checking this.
5. Open guest Relocation → **Virtual Camera**. Keep/select the desired image/video.
6. Turn **Virtual Camera ON**, choose **Automatic detection** or **Relocation module**.
7. Turn **Camera2 / CameraX compatibility ON**. This option is persistent and defaults
   OFF, independently of the main switch. Camera1 behavior remains available.
8. Open **Target Applications**. Select the same package names enabled in LSPosed
   scope. You may enter a custom package manually; the media provider also verifies
   caller UID/package ownership. Selection in only one list is insufficient.
9. First run **Test Camera2 preview / capture / save**. It opens a real Camera2
   consumer in the same Relocation APK, rather than the internal mock preview.
10. Verify preview visually. Press **Capture Camera2 JPEG**. The test must report
    a received JPEG with simulated provenance/capture timestamp.
11. Press **Save received JPEG to Gallery**. Grant storage permission on Android 9
    if requested, then verify the new Gallery file. “Received” alone is not “saved”.
12. The test can switch front/rear and legacy-list/SessionConfiguration session APIs.
    Repeat the capture/save check for each mode you actually need.
13. Reopen each selected external target. Verify its preview, capture button,
    resulting Gallery file and disable behavior separately. `com.android.camera2`
    is a package name; that app may actually use Camera1.

## OFF, lifecycle aur recovery

The module changes session output surfaces, so OFF cannot mutate an already
configured Camera2 session back into a physical session safely. OFF stops the
feed and closes tracked Camera2 devices; reopen the target to configure its normal
physical camera session. Removing scope/target selection stops future access.
If the guest/framework caches the previous APK, restart the guest and compare the
engine revision. Do not wipe the VM, unlock the host bootloader, or clear app data.

## Unsupported paths and practical limits

- This first experimental backend is limited to **Android 9/API28**. Other Android
  versions retain Camera1/internal capability checks; enabling the new switch is
  not evidence of Camera2 replacement on those versions.
- Private ImageReader/HardwareBuffer/native paths, protected buffers, RAW/DNG,
  hardware video-encoder surfaces, recording replacement, physical-camera output
  selection, shared/deferred outputs, reprocessing and high-speed sessions are
  unsupported. Such a session is rejected from virtualization/reported unsupported.
- JPEG generation is bounded to a 1920px edge; YUV conversion is bounded to 4M pixels.
  Preview uses bounded ten-frame/s software rendering. This is a compatibility
  implementation, not sensor-resolution/real-time video certification.
- Per-app crop, orientation, CameraX extensions, bursts and unusual buffer ownership
  require their own device tests. JNI consumers that bypass public Plane getters
  do not receive a promised replacement. Third-party apps may rewrite/strip EXIF.
- Standard capture callbacks/results still depend on the guest's real Camera2 HAL.
  A VM forwarding Camera1 successfully does not establish Camera2 HAL compatibility.
- The module must already run in the target process. Root manager installation,
  Developer Options, mock-location selection, app import, or target-list selection
  alone does not grant camera interception.

## Results and evidence

See [verification](VERIFICATION.md) for executed builds/tests and actual device
observations. Host frame/EXIF/MediaStore tests do not prove a guest hook or a social
app works. No WhatsApp, Snapchat, Instagram or OEM camera support is certified.
Internal simulation remains available without a framework.

## Source and technical references

Session/request interception was reviewed against MIT-licensed
[Yaahua/vcam](https://github.com/Yaahua/vcam). Its required MIT notice remains in
`android/app/src/main/assets/notices/vcam-MIT.txt`. This implementation uses the
existing private, UID/allowlist-gated Relocation feed rather than public shared
media paths or copied Gradle versions. No CamSwap GPL source was copied.

Android describes separate capture results and image buffers in
[capture sessions and requests](https://developer.android.com/media/camera/camera2/capture-sessions-requests).
Image ownership and buffer lifecycle follow the
[ImageReader contract](https://developer.android.com/reference/android/media/ImageReader).
