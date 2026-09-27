# Mock Location Tester

A minimal Flutter + native Android (Kotlin) application for testing mock
locations on a developer-controlled device.

The UI is a single screen that shows the device's current coordinates, lets you
enter a custom latitude/longitude and injects those coordinates into Android's
mock location framework through a native foreground service.

> Only use this on devices you own or control. It does **not** bypass any
> Android security restriction: Android requires you to explicitly select the
> app as the mock location app in Developer Options.

## Features

- Single screen: current location, permission status, mock status
- Latitude / longitude inputs with `-90..90` / `-180..180` validation
- Start / update / stop mock location
- Native Kotlin `MockLocationManager` built on `LocationManager` test providers
  (`addTestProvider` / `setTestProviderEnabled` / `setTestProviderLocation` /
  `removeTestProvider`)
- Native foreground service (`foregroundServiceType="location"`) that keeps
  publishing the coordinates every 1000 ms while the app is backgrounded
- Persistent low-importance notification while the simulation is running
- Clear guidance when the app is not selected as the mock location app, with a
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
  main.dart
  screens/
    location_screen.dart
  services/
    location_service.dart        # MethodChannel wrapper
    permission_service.dart      # runtime permission flow
android/app/src/main/kotlin/com/example/mock_location_app/
  MainActivity.kt                # MethodChannel handlers
  MockLocationManager.kt         # test provider + 1s publish loop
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

Error codes: `PERMISSION_DENIED`, `MOCK_APP_NOT_SELECTED`, `INVALID_ARGUMENT`,
`LOCATION_UNAVAILABLE`, `SERVICE_ERROR`, `BUSY`.

## Setup

1. **Enable Developer Options** — `Settings → About phone` → tap *Build number*
   seven times.
2. **Select the mock location app** — `Settings → Developer options →
   Select mock location app → Mock Location Tester`.
3. **Grant the location permission** when the app asks for it (Android 13+ also
   asks for notifications so the foreground-service notification is visible).

The app shows `Mock Location App: NOT SELECTED` and an
**Open Developer Settings** button whenever step 2 has not been done.

## Build & install

```bash
# from the project root
flutter pub get
flutter analyze
flutter test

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

| Scenario | Expected result |
| --- | --- |
| First launch | Real coordinates (or `--` until the first fix), mock status `OFF` |
| Location permission denied | Clear error, no service started |
| Mock location app not selected | `NOT SELECTED` badge, instructions, Developer Settings button |
| Latitude `120` / longitude `200` | Inline validation error, nothing is sent natively |
| Change Location | Service starts, notification appears, status `ON` |
| Edit coordinates while running | `Update Coordinates` refreshes the running provider |
| Stop Mock | Test provider removed, normal GPS restored, status `OFF` |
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
