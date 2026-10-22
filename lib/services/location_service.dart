import 'package:flutter/services.dart';

import '../models/simulated_location.dart';

/// Thin wrapper over the native Android MethodChannel.
///
/// Channel: com.example.location_override/location
///
/// Native replies with `result.success(...)` on success and throws a
/// [PlatformException] with a machine readable `code` on failure:
///  - PERMISSION_DENIED
///  - MOCK_APP_NOT_SELECTED
///  - INVALID_ARGUMENT
///  - LOCATION_UNAVAILABLE
///  - SERVICE_ERROR
class LocationService {
  static const MethodChannel _channel = MethodChannel(
    'com.example.location_override/location',
  );

  static Future<Map<String, dynamic>> developerResetStatus() async =>
      await _channel.invokeMapMethod<String, dynamic>('developerResetStatus') ??
      {};
  static Future<void> setDeveloperReset(bool enabled) =>
      _channel.invokeMethod<void>('setDeveloperReset', {'enabled': enabled});
  static Future<void> acknowledgeDeveloperReset() =>
      _channel.invokeMethod<void>('acknowledgeDeveloperReset');

  /// Returns a map with `latitude`, `longitude`, `accuracy`, `provider`,
  /// `isMock` and `time` (millis since epoch).
  static Future<Map<String, dynamic>> getCurrentLocation() async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'getCurrentLocation',
    );
    if (result == null) return <String, dynamic>{};
    return result.map((key, value) => MapEntry(key.toString(), value));
  }

  /// Only the opt-in Developer Options reset uses this filtered native request.
  static Future<Map<String, dynamic>> getRealLocation() async =>
      await _channel.invokeMapMethod<String, dynamic>('getRealLocation') ?? {};

  /// Best-effort reverse geocode for the stamp's address line.
  /// Returns null when no address is available — never throws, never fakes.
  static Future<String?> reverseGeocode(
    double latitude,
    double longitude,
  ) async {
    try {
      final line = await _channel.invokeMethod<String>(
        'reverseGeocode',
        <String, Object>{'latitude': latitude, 'longitude': longitude},
      );
      if (line == null || line.trim().isEmpty) return null;
      return line.trim();
    } catch (_) {
      return null;
    }
  }

  static Future<void> startMockLocation(double latitude, double longitude) {
    return _invokeCoordinates('startMockLocation', latitude, longitude);
  }

  static Future<void> updateMockLocation(double latitude, double longitude) {
    return _invokeCoordinates('updateMockLocation', latitude, longitude);
  }

  static Future<void> stopMockLocation() async {
    await _channel.invokeMethod('stopMockLocation');
  }

  /// Starts the session with a fully populated simulated fix (speed, bearing,
  /// altitude; spec §9). Extra fields are ignored by older native builds.
  static Future<void> startMockLocationAt(SimulatedLocation fix) async {
    await _channel.invokeMethod('startMockLocation', fix.toChannelArguments());
  }

  /// Publishes the next simulated fix on an already running session.
  static Future<void> pushMockLocation(SimulatedLocation fix) async {
    await _channel.invokeMethod('updateMockLocation', fix.toChannelArguments());
  }

  /// Posts a local notification (used for autopilot arrival, spec §12).
  static Future<void> showArrivalNotification(String title, String body) async {
    try {
      await _channel.invokeMethod('showArrivalNotification', <String, dynamic>{
        'title': title,
        'body': body,
      });
    } on PlatformException {
      // Notification is best effort; arrival already surfaced in the UI.
    } on MissingPluginException {
      // Test environment without a native side.
    }
  }

  /// Live native publish interval (spec §10): clamped 500..10000 ms, applied
  /// without restarting the session.
  static Future<void> setLocationUpdateInterval(int milliseconds) async {
    try {
      await _channel.invokeMethod(
        'setLocationUpdateInterval',
        <String, dynamic>{'milliseconds': milliseconds},
      );
    } on PlatformException {
      // Native falls back to its default interval.
    } on MissingPluginException {
      // Test environment without a native side.
    }
  }

  static Future<bool> getMockLocationStatus() async {
    final result = await _channel.invokeMethod<bool>('getMockLocationStatus');
    return result ?? false;
  }

  /// Whether this app is currently selected as the device's location
  /// override app (Developer Options).
  static Future<bool> isMockLocationAppSelected() async {
    final result = await _channel.invokeMethod<bool>(
      'isMockLocationAppSelected',
    );
    return result ?? false;
  }

  /// Opens the Developer Options screen (falls back to app details settings).
  static Future<bool> openDeveloperSettings() async {
    final result = await _channel.invokeMethod<bool>('openDeveloperSettings');
    return result ?? false;
  }

  static Future<void> _invokeCoordinates(
    String method,
    double latitude,
    double longitude,
  ) async {
    await _channel.invokeMethod(method, <String, dynamic>{
      'latitude': latitude,
      'longitude': longitude,
    });
  }
}
