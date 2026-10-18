# Relocation

Current Android navigation: **Map · Virtual Camera · Cam · Settings**. The older
phase descriptions below are historical. Virtual Camera includes app-local media
simulation, a scoped Camera1 module, and an opt-in experimental Android 9
Camera2 preview/JPEG/YUV backend. Compatible CameraX plane consumers may use
that backend; universal third-party support is not claimed. See
[Camera2 setup and limits](docs/CAMERA2_COMPATIBILITY.md).

Start with the [complete setup and troubleshooting guide](docs/SETUP_AND_TROUBLESHOOTING.md)
(Roman Urdu, with exact UI labels). It covers another-device installation,
permissions, normal non-root use, Virtual Master guest setup, LSPosed scope,
capture/save issues, metadata, rollback, and validation. Executed checks and
device-specific limitations are recorded in [verification results](docs/VERIFICATION.md).

A Flutter + native Android (Kotlin) application for testing mock locations on a
developer-controlled device.

**Phase 1** is a single screen that shows the device's current coordinates, lets
you enter a custom latitude/longitude and injects those coordinates into
Android's mock location framework through a native foreground service.

**Phase 2** turns it into an interactive GPS movement simulator: a three-tab
shell (Override | Map | Settings), an interactive 3D map (MapLibre +
OpenFreeMap), five vehicles, hold-style directional controls, road-constrained
movement driven by the OpenStreetMap road graph (Overpass), and an autopilot
with arrival notifications — all feeding the same native mock service.

> Only use this on devices you own or control. It does **not** bypass any
> Android security restriction: Android requires you to explicitly select the
> app as the mock location app in Developer Options.

## Features

### Phase 2 — GPS movement simulator

- Three-tab shell (Override | Map | Settings); the **Map** tab opens first and
  the shell hides entirely in landscape (a back button returns to portrait)
- Interactive 3D map with free OpenFreeMap styles (`liberty` / `positron` /
  `dark`) — no API key, no usage limits
- Five vehicles (walking, bicycle, motorcycle, car, bus) with fixed per-vehicle
  speed ranges and realistic acceleration; the selector is an icon-only toggle
  that expands an icons-only list
- Hold-style controls (LEFT/RIGHT left, FWD/BACK right) with press-and-hold
  semantics; first press auto-starts the full session
- Road-constrained movement: Overpass road graph + A\* routing, on-road
  snapping; off-road positions are never invented (spec §7)
- Destination via long-press, plain tap in **pick-on-map** mode, or a typed
  latitude/longitude form; autopilot drives to it and shows distance/ETA
- Arrival: top toast + native notification (tap opens the app)
- Toasts are anchored to the screen top — stacked vertically in portrait,
  laid out horizontally in landscape
- Camera follow with auto bearing while moving; **Recenter** re-fetches the
  device fix and centers the camera on it
- Default position = the user's real device location (mock fixes only once a
  session runs); Settings → **Reset location** snaps back to the real fix
- Settings: publish interval, target speed (bounded slider), map style,
  camera follow, arrival notifications, toast toggle, permission management

### Phase 1 — manual override

- Single screen: current location, permission status, relocation status
- Latitude / longitude inputs with `-90..90` / `-180..180` validation
- Start / update / stop the relocation
- Native Kotlin `MockLocationManager` built on `LocationManager` test providers
  (`addTestProvider` / `setTestProviderEnabled` / `setTestProviderLocation` /
  `removeTestProvider`)
- Native foreground service (`foregroundServiceType="location"`) that keeps
  publishing the coordinates every 1000 ms while the app is backgrounded
- Persistent low-importance notification while the simulation is running
- Clear guidance when the app is not selected as the location override app, with a
  button that opens Developer Options
- No reboot receiver: the simulation never restarts by itself

## Requirements

- Flutter 3.x (stable) with Dart `^3.13`
- Android Studio / Android SDK (min SDK **26**, target SDK = current stable)
- A physical Android device or emulator with Developer Options available
  (emulators usually ship pre-configured as their own mock location app)

## Project structure

```
lib/
  main.dart                      # provider entry point
  screens/
    home_shell.dart              # 3-tab shell + top toast overlay
    location_screen.dart         # Phase 1 Override tab
    map_screen.dart              # Phase 2 3D map tab (projection, pick mode)
    settings_screen.dart         # Settings tab
    map_service.dart             # OpenFreeMap styles + default camera
  controllers/
    simulation_controller.dart   # shared state machine (spec §8)
    movement_controller.dart     # engine + autopilot (spec §6)
  models/
    simulated_location.dart, vehicle_type.dart, vehicle_config.dart,
    simulation_state.dart, app_toast.dart
  services/
    location_service.dart        # MethodChannel wrapper
    permission_service.dart      # runtime permission flow
    road_matching_service.dart   # OSM graph + A* + on-road snapping
    routing_service.dart         # Overpass route fetch (spec §7)
    simulation_service.dart      # fix publish loop (spec §10)
  widgets/
    simulation_status.dart, vehicle_selector.dart, movement_controls.dart,
    autopilot_panel.dart, vehicle_marker.dart
  config/simulation_constants.dart
test/
  widget_test.dart               # Phase 1 tab tests
  app_shell_test.dart            # Phase 2 shell/map/settings tests
  unit_tests.dart                # pure Dart tests (run explicitly, see below)
android/app/src/main/kotlin/com/relocation/app/
  MainActivity.kt                # MethodChannel handlers + arrival notification
  MockLocationManager.kt         # test provider + publish loop
  MockLocationService.kt         # foreground service + notification
android/app/src/main/AndroidManifest.xml
```

### MethodChannel

Channel name: `com.example.location_override/location`

| Method | Arguments | Result |
| --- | --- | --- |
| `getCurrentLocation` | – | `Map(latitude, longitude, accuracy, provider, isMock, time)` |
| `startMockLocation` | `latitude`, `longitude` | `true` or `PlatformException` |
| `updateMockLocation` | `latitude`, `longitude` | `true` or `PlatformException` |
| `stopMockLocation` | – | `true` or `PlatformException` |
| `getMockLocationStatus` | – | `bool` |
| `isMockLocationAppSelected` | – | `bool` |
| `openDeveloperSettings` | – | `bool` |
| `startMockLocation` / `updateMockLocation` | full fix map (`latitude`, `longitude`, `speedMps`, `bearing`, `altitude`, `accuracy`, …) | `true` or `PlatformException` |
| `setLocationUpdateInterval` | `milliseconds` (500..10000) | `true` |
| `showArrivalNotification` | `title`, `body` (tap opens the app) | `true` |

Error codes: `PERMISSION_DENIED`, `MOCK_APP_NOT_SELECTED`, `INVALID_ARGUMENT`,
`LOCATION_UNAVAILABLE`, `SERVICE_ERROR`, `BUSY`.

## Setup

1. **Enable Developer Options** — `Settings → About phone` → tap *Build number*
   seven times.
2. **Select the mock location app** — `Settings → Developer options →
   pick this app as the location override app`.
3. **Grant the location permission** when the app asks for it (Android 13+ also
   asks for notifications so the foreground-service notification is visible).

The app shows `Selected app: NOT SELECTED` and an
**Open Developer Settings** button whenever step 2 has not been done.

## Build & install

```bash
# from the project root
flutter pub get
flutter analyze              # must report 0 issues
flutter test                 # widget tests (test/*_test.dart)
flutter test test/unit_tests.dart   # pure Dart unit tests (not auto-picked)

# debug APK
flutter build apk --debug

# install on a connected device
flutter install --debug
# or
adb install -r build/app/outputs/flutter-apk/app-debug.apk

# run directly
flutter run
```

Release build (signed with the debug key by default):

```bash
flutter build apk --release
```

## Testing checklist

### Phase 2

| Scenario | Expected result |
| --- | --- |
| First launch | Map tab opens; camera centers on the real device fix; vehicle marker at the fix |
| Rotate to landscape | Tab bar disappears (full-screen map); back button returns to portrait |
| Tap **Set destination** | Pick mode: a plain tap on the map stores the destination, panel + top toast appear |
| Keyboard icon next to it | Coordinate form with `-90..90` / `-180..180` validation |
| Long-press the map | Destination dropped at the pressed point |
| Vehicle toggle (top-left) | Icons-only list expands/collapses; selecting keeps the list for re-selection |
| Hold FWD | Session auto-starts; vehicle accelerates per vehicle limits; camera follows with bearing |
| Drag the map | Camera follow suspends; **Recenter** re-enables it and re-centers on the device fix |
| Start autopilot without road data | Status banner + red top toast: refused (no off-road driving) |
| Settings → Reset location | Fix snaps back to the real position; running session re-syncs in place |
| Arrival | Green top toast + notification; tapping the notification opens the app |

### Phase 1

| Scenario | Expected result |
| --- | --- |
| First launch | Real coordinates (or `--` until the first fix), mock status `OFF` |
| Location permission denied | Clear error, no service started |
| Override app not selected | `NOT SELECTED` badge, instructions, Developer Settings button |
| Latitude `120` / longitude `200` | Inline validation error, nothing is sent natively |
| Change Location | Service starts, notification appears, status `ON` |
| Edit coordinates while running | `Update Coordinates` refreshes the running provider |
| Stop Relocation | Test provider removed, normal GPS restored, status `OFF` |
| App backgrounded | Foreground service keeps publishing every second |
| App reopened | Status and coordinates refresh (3 s poll) |
| Process killed / reboot | Simulation does **not** restart by itself |
| Other location apps | See the injected fix, Android shows its mock-location indicator |

Verify delivery with `adb`:

```bash
adb shell dumpsys location | grep -i mock
adb logcat -s MockLocationManager MockLocationService
```

## Notes

- The `gps` test provider is overridden while mocking, so every app on the
  device receives the injected coordinates and Android's standard mock-location
  indicator is shown.
- `ACCESS_MOCK_LOCATION` is declared only so the app appears in the Developer
  Options list; it is never granted automatically.
- Root, hidden-API and anti-spoofing tricks are intentionally **not** used.

## Virtual Camera and guided setup

The existing app now includes a **Virtual Camera** tab with app-private image/video
selection, internal preview, persistent controls and simulated JPEG capture/share.
No root or LSPatch is needed for this internal simulator. **This build does not
replace the camera feed of other apps on a standard non-rooted phone.** Optional
external integration requires separate, compatible interception work.

On launch, expand the setup accordion to grant the required permissions, select
Relocation as the mock-location provider, and disable battery optimization for
Relocation. Android verifies each step before opening the app. Settings includes
a reusable setup guide. Original mock-location and GPS-stamp camera features
remain available. The separate Override navigation item was removed.

Select Image/Video in Virtual Camera, turn on the switch, then press **Capture
simulated photo**. Generated JPEGs are labeled simulated and record the virtual
capture event time; source media remains unchanged. The supplied SVG is used in
app icons, splash, onboarding and Settings, with reusable purple branding assets.

See [implementation and limitations](docs/VIRTUAL_CAMERA.md) and
[executed verification](docs/VERIFICATION.md) for architecture, reference review,
metadata behavior, setup details and the compatibility matrix.

Native capability checks and the latest UI fixes are documented in [Native Camera API](docs/NATIVE_CAMERA_API.md). Automatic checks official Android support first and falls back to the internal simulator when camera creation is unavailable.
