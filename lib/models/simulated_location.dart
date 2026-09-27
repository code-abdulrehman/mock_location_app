import 'vehicle_type.dart';

/// A fully populated simulated GPS fix.
///
/// Carries everything Android's `android.location.Location` needs, including
/// speed in m/s and bearing in degrees (spec §9).
class SimulatedLocation {
  SimulatedLocation({
    required this.latitude,
    required this.longitude,
    required this.speedMps,
    required this.bearing,
    this.altitude = 0,
    this.accuracy = 3,
    this.vehicleType = VehicleType.car,
    this.isActive = false,
    int? timestampMillis,
    int? elapsedRealtimeNanos,
  })  : timestampMillis = timestampMillis ??
            DateTime.now().millisecondsSinceEpoch,
        elapsedRealtimeNanos = elapsedRealtimeNanos ?? 0;

  final double latitude;
  final double longitude;

  /// Horizontal speed in meters per second (Android `Location.speed`).
  final double speedMps;

  /// Heading in degrees, clockwise from true north.
  final double bearing;

  final double altitude;
  final double accuracy;
  final VehicleType vehicleType;

  /// Whether the native mock-location session is currently publishing this
  /// fix. Distinguishes "map has a marker" from "Android sees this location".
  final bool isActive;

  final int timestampMillis;
  final int elapsedRealtimeNanos;

  double get speedKmh => speedMps * 3.6;

  static final SimulatedLocation zero = SimulatedLocation(
    latitude: 0,
    longitude: 0,
    speedMps: 0,
    bearing: 0,
  );

  SimulatedLocation copyWith({
    double? latitude,
    double? longitude,
    double? speedMps,
    double? bearing,
    double? altitude,
    double? accuracy,
    VehicleType? vehicleType,
    bool? isActive,
    int? timestampMillis,
    int? elapsedRealtimeNanos,
  }) {
    return SimulatedLocation(
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      speedMps: speedMps ?? this.speedMps,
      bearing: bearing ?? this.bearing,
      altitude: altitude ?? this.altitude,
      accuracy: accuracy ?? this.accuracy,
      vehicleType: vehicleType ?? this.vehicleType,
      isActive: isActive ?? this.isActive,
      timestampMillis: timestampMillis ?? this.timestampMillis,
      elapsedRealtimeNanos: elapsedRealtimeNanos ?? this.elapsedRealtimeNanos,
    );
  }

  Map<String, dynamic> toChannelArguments() => <String, dynamic>{
        'latitude': latitude,
        'longitude': longitude,
        'speed': speedMps,
        'bearing': bearing,
        'altitude': altitude,
        'accuracy': accuracy,
        'timestampMillis': timestampMillis,
        'elapsedRealtimeNanos': elapsedRealtimeNanos,
      };

  @override
  String toString() =>
      'SimulatedLocation(${latitude.toStringAsFixed(5)}, '
      '${longitude.toStringAsFixed(5)}, ${speedKmh.toStringAsFixed(1)} km/h, '
      'brg ${bearing.toStringAsFixed(0)}°, active $isActive)';
}
