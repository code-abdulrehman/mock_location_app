import '../models/vehicle_type.dart';

/// Source-of-truth simulation constants (spec §5, §10, §11).
///
/// The min/max speed bounds are code constants only; they are surfaced in the
/// UI as the hard limits of a bounded speed slider and are never editable.
class SimulationConstants {
  SimulationConstants._();

  // ------------------------------------------------------------------ speeds
  // Speeds are authored in km/h. Conversion to m/s happens only when the
  // value is handed to Android's Location.speed (spec §9).

  static const Map<VehicleType, double> minSpeedKmh = {
    VehicleType.walking: 2,
    VehicleType.bicycle: 6,
    VehicleType.motorcycle: 10,
    VehicleType.car: 15,
    VehicleType.bus: 15,
  };

  static const Map<VehicleType, double> maxSpeedKmh = {
    VehicleType.walking: 6,
    VehicleType.bicycle: 25,
    VehicleType.motorcycle: 120,
    VehicleType.car: 130,
    VehicleType.bus: 60,
  };

  /// Initial target speed when a vehicle starts moving (within [minSpeedKmh]
  /// .. [maxSpeedKmh]). Users may override it at runtime through the bounded
  /// speed slider in Settings.
  static const Map<VehicleType, double> defaultSpeedKmh = {
    VehicleType.walking: 4,
    VehicleType.bicycle: 14,
    VehicleType.motorcycle: 45,
    VehicleType.car: 50,
    VehicleType.bus: 35,
  };

  /// Per-vehicle acceleration in m/s² — realistic ramp-up from standstill
  /// (e.g. a car needs ~6 s to reach 55 km/h at 2.5 m/s², not 1–2 s).
  static const Map<VehicleType, double> accelerationMps2 =
      <VehicleType, double>{
    VehicleType.walking: 1.2,
    VehicleType.bicycle: 0.8,
    VehicleType.motorcycle: 2.4,
    VehicleType.car: 2.5,
    VehicleType.bus: 1.2,
  };

  /// Per-vehicle comfortable braking rate in m/s².
  static const Map<VehicleType, double> decelerationMps2 =
      <VehicleType, double>{
    VehicleType.walking: 2.5,
    VehicleType.bicycle: 2.5,
    VehicleType.motorcycle: 4.0,
    VehicleType.car: 3.5,
    VehicleType.bus: 2.5,
  };

  /// Reverse driving speed factor while the BACKWARD control is held.
  static const double backwardSpeedFactor = 0.5;

  // ------------------------------------------------------- publish interval

  static const int defaultPublishIntervalMs = 2500;
  static const int minPublishIntervalMs = 500;
  static const int maxPublishIntervalMs = 10000;

  /// The seven interval chips offered in Settings (spec §12).
  static const List<int> publishIntervalOptionsMs = [
    500,
    1000,
    1500,
    2500,
    5000,
    7500,
    10000,
  ];

  static int clampPublishInterval(int ms) =>
      ms.clamp(minPublishIntervalMs, maxPublishIntervalMs);

  // ------------------------------------------------------------- road graph

  /// Overpass instances tried in order; the first healthy one wins per fetch.
  static const List<String> overpassEndpoints = [
    'https://overpass-api.de/api/interpreter',
    'https://overpass.kumi.systems/api/interpreter',
  ];

  static const String overpassUserAgent =
      'MockLocationTester/1.0 (open source GPS simulation app)';

  /// Road cells are ~1.1 deg x 1.1 deg boxes keyed by their south-west corner.
  static const double roadCellDegrees = 0.01;

  /// Start fetching the adjacent cell when closer than this to its edge.
  static const double prefetchMarginMeters = 100;

  /// LRU capacity for cached road cells.
  static const int maxCachedRoadCells = 10;

  /// A position further than this from every allowed way is "off-road": the
  /// vehicle holds position instead of floating (spec §7).
  static const double snapRadiusMeters = 50;

  /// Autopilot stops (and notifies) within this radius of the destination.
  static const double arrivalRadiusMeters = 10;

  /// Autopilot options are hidden for now (long-press pin, Set destination
  /// bar, coordinate dialog, Start panel, status strip, route preview) —
  /// we cannot support autopilot in this build. The feature code is kept,
  /// only gated behind this switch; flip to true to bring the options back.
  ///
  /// Deliberately `static final` (not `const`) so the analyzer keeps the
  /// gated paths visible instead of reporting them as dead code.
  static final bool autopilotEnabled = false;

  // ------------------------------------------------------------ publish data

  /// Horizontal accuracy reported with every simulated fix (spec §9).
  static const double locationAccuracyMeters = 3;
}
