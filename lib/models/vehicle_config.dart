import 'vehicle_type.dart';

/// Static per-vehicle configuration: speed bounds (from
/// [SimulationConstants]) plus the OSM access rules used to decide whether a
/// way may be driven (spec §7 road-network constraints).
class VehicleConfig {
  const VehicleConfig({
    required this.type,
    required this.minSpeedKmh,
    required this.maxSpeedKmh,
    required this.defaultSpeedKmh,
    required this.respectsOneway,
    required this.allowedHighways,
    required this.accessTagKeys,
  });

  final VehicleType type;
  final double minSpeedKmh;
  final double maxSpeedKmh;
  final double defaultSpeedKmh;

  /// Whether forward motion must follow the way's oneway direction (motor
  /// vehicles) or may travel both ways (walking, bicycle).
  final bool respectsOneway;

  /// `highway=*` values this vehicle may use unless an access tag says
  /// otherwise.
  final Set<String> allowedHighways;

  /// Tags checked first for an explicit yes/no for this vehicle
  /// (e.g. foot for walking, bicycle for bicycles, motorcar for cars).
  final List<String> accessTagKeys;

  // ------------------------------------------------------------- rule tables

  static const Set<String> hardBlockedHighways = {
    'construction',
    'proposed',
    'raceway',
    'planned',
    'elevator',
    'escalator',
  };

  static const Set<String> blockedAccessValues = {
    'no',
    'private',
    'permit',
    'customers',
    'agricultural',
    'forestry',
    'military',
  };

  static const Set<String> allowedAccessValues = {
    'yes',
    'designated',
    'permissive',
    'official',
    'destination',
    'public',
  };

  static const Set<String> _motorHighways = {
    'motorway',
    'motorway_link',
    'trunk',
    'trunk_link',
    'primary',
    'primary_link',
    'secondary',
    'secondary_link',
    'tertiary',
    'tertiary_link',
    'unclassified',
    'residential',
    'living_street',
    'service',
  };

  static const Set<String> _walkHighways = {
    'footway',
    'path',
    'pedestrian',
    'steps',
    'living_street',
    'residential',
    'unclassified',
    'service',
    'track',
    'tertiary',
    'secondary',
    'primary',
  };

  static const Set<String> _bicycleHighways = {
    'cycleway',
    'path',
    'footway',
    'pedestrian',
    'living_street',
    'residential',
    'unclassified',
    'service',
    'track',
    'tertiary',
    'secondary',
    'primary',
  };

  // ------------------------------------------------------------------- table

  static const Map<VehicleType, VehicleConfig> all = {
    VehicleType.walking: VehicleConfig(
      type: VehicleType.walking,
      minSpeedKmh: 2,
      maxSpeedKmh: 6,
      defaultSpeedKmh: 4,
      respectsOneway: false,
      allowedHighways: _walkHighways,
      accessTagKeys: ['foot'],
    ),
    VehicleType.bicycle: VehicleConfig(
      type: VehicleType.bicycle,
      minSpeedKmh: 6,
      maxSpeedKmh: 25,
      defaultSpeedKmh: 14,
      respectsOneway: false,
      allowedHighways: _bicycleHighways,
      accessTagKeys: ['bicycle'],
    ),
    VehicleType.motorcycle: VehicleConfig(
      type: VehicleType.motorcycle,
      minSpeedKmh: 10,
      maxSpeedKmh: 120,
      defaultSpeedKmh: 45,
      respectsOneway: true,
      allowedHighways: _motorHighways,
      accessTagKeys: ['motorcycle', 'motor_vehicle'],
    ),
    VehicleType.car: VehicleConfig(
      type: VehicleType.car,
      minSpeedKmh: 15,
      maxSpeedKmh: 130,
      defaultSpeedKmh: 50,
      respectsOneway: true,
      allowedHighways: _motorHighways,
      accessTagKeys: ['motorcar', 'motor_vehicle'],
    ),
    VehicleType.bus: VehicleConfig(
      type: VehicleType.bus,
      minSpeedKmh: 15,
      maxSpeedKmh: 60,
      defaultSpeedKmh: 35,
      respectsOneway: true,
      allowedHighways: _motorHighways,
      accessTagKeys: ['bus', 'psv', 'motor_vehicle'],
    ),
  };

  // Access decisions are validated against the constants table in tests so
  // the two sources of truth cannot drift.

  static VehicleConfig of(VehicleType type) => all[type]!;

  // ------------------------------------------------------------------ access

  /// Decides whether an OSM way (given its tags) may be used by [type].
  ///
  /// Order: hard blocks -> explicit vehicle deny -> generic access deny ->
  /// explicit vehicle allow -> highway allow-list.
  static bool isWayAllowed(Map<String, String> tags, VehicleType type) {
    final highway = tags['highway'];
    if (highway == null || hardBlockedHighways.contains(highway)) return false;

    final config = of(type);

    var explicitlyAllowed = false;
    for (final key in config.accessTagKeys) {
      final value = tags[key];
      if (value == null) continue;
      if (blockedAccessValues.contains(value)) return false;
      if (allowedAccessValues.contains(value)) explicitlyAllowed = true;
    }

    final access = tags['access'];
    if (access != null &&
        blockedAccessValues.contains(access) &&
        !explicitlyAllowed) {
      return false;
    }

    if (explicitlyAllowed) return true;
    return config.allowedHighways.contains(highway);
  }

  /// Parses an OSM `oneway` tag into a direction multiplier for motor
  /// traffic: 1 = forward only, -1 = backward only, 0 = both ways.
  static int onewayDirection(Map<String, String> tags) {
    final oneway = tags['oneway'];
    if (oneway == null || oneway == 'no' || oneway == '0' || oneway == 'false') {
      return 0;
    }
    if (oneway == '-1' || oneway == 'reverse') return -1;
    return 1;
  }
}
