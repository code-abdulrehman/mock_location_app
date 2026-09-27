import 'package:flutter/services.dart';

class LocationService {
  static const MethodChannel _channel = MethodChannel('com.example.location_override/location');

  static Future<Map<dynamic, dynamic>> getCurrentLocation() async {
    final result = await _channel.invokeMethod('getCurrentLocation');
    return result ?? {};
  }

  static Future<bool> startMockLocation(double lat, double longitude) async {
    final result = await _channel.invokeMethod('startMockLocation', {
      'latitude': lat,
      'longitude': longitude,
    });
    return result == true;
  }

  static Future<bool> updateMockLocation(double lat, double longitude) async {
    final result = await _channel.invokeMethod('updateMockLocation', {
      'latitude': lat,
      'longitude': longitude,
    });
    return result == true;
  }

  static Future<bool> stopMockLocation() async {
    final result = await _channel.invokeMethod('stopMockLocation');
    return result == true;
  }

  static Future<bool> getMockLocationStatus() async {
    final result = await _channel.invokeMethod('getMockLocationStatus');
    return result == true;
  }
}
