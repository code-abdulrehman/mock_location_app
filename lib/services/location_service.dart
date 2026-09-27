import 'package:flutter/services.dart';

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
  static const MethodChannel _channel =
      MethodChannel('com.example.location_override/location');

  /// Returns a map with `latitude`, `longitude`, `accuracy`, `provider`,
  /// `isMock` and `time` (millis since epoch).
  static Future<Map<String, dynamic>> getCurrentLocation() async {
    final result =
        await _channel.invokeMethod<Map<dynamic, dynamic>>('getCurrentLocation');
    if (result == null) return <String, dynamic>{};
    return result.map((key, value) => MapEntry(key.toString(), value));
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

  static Future<bool> getMockLocationStatus() async {
    final result = await _channel.invokeMethod<bool>('getMockLocationStatus');
    return result ?? false;
  }

  /// Whether this app is currently selected as the device's mock location app
  /// (Developer Options -> Select mock location app).
  static Future<bool> isMockLocationAppSelected() async {
    final result =
        await _channel.invokeMethod<bool>('isMockLocationAppSelected');
    return result ?? false;
  }

  /// Opens the Developer Options screen (falls back to app details settings).
  static Future<bool> openDeveloperSettings() async {
    final result =
        await _channel.invokeMethod<bool>('openDeveloperSettings');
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
