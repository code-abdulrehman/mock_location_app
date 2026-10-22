import 'package:maplibre_gl/maplibre_gl.dart';

import 'vehicle_config.dart';
import 'vehicle_type.dart';

/// One OSM way: a named polyline plus the access decisions computed from its
/// tags at parse time (spec §7).
class RoadSegment {
  RoadSegment({
    required this.wayId,
    required this.name,
    required this.highway,
    required this.points,
    required this.allowedVehicles,
    required this.onewayDirection,
    Map<String, String>? tags,
  }) : tags = tags ?? const <String, String>{};

  final int wayId;
  final String? name;
  final String highway;

  /// Full way geometry, in OSM node order.
  final List<LatLng> points;

  /// Precomputed per-vehicle permission so graph queries never re-run the
  /// tag rules.
  final Set<VehicleType> allowedVehicles;

  /// Direction multiplier for vehicles that respect oneway: 1 = forward only,
  /// -1 = backward only, 0 = both ways.
  final int onewayDirection;

  final Map<String, String> tags;

  bool allows(VehicleType vehicle) => allowedVehicles.contains(vehicle);

  /// Parses one Overpass `way` element. Returns null when the geometry is
  /// degenerate (fewer than two points).
  static RoadSegment? fromOverpassWay(Map<String, dynamic> element) {
    final wayId = (element['id'] as num?)?.toInt();
    final geometry = element['geometry'];
    if (wayId == null || geometry is! List) return null;

    final points = <LatLng>[];
    for (final entry in geometry) {
      if (entry is! Map) continue;
      final lat = (entry['lat'] as num?)?.toDouble();
      final lon = (entry['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      points.add(LatLng(lat, lon));
    }
    if (points.length < 2) return null;

    final rawTags = element['tags'];
    final tags = <String, String>{};
    if (rawTags is Map) {
      rawTags.forEach((key, value) {
        if (key is String && value != null) tags[key] = value.toString();
      });
    }

    final highway = tags['highway'] ?? 'unknown';
    final allowed = <VehicleType>{
      for (final vehicle in VehicleType.values)
        if (VehicleConfig.isWayAllowed(tags, vehicle)) vehicle,
    };
    if (allowed.isEmpty) return null;

    return RoadSegment(
      wayId: wayId,
      name: tags['name'],
      highway: highway,
      points: points,
      allowedVehicles: allowed,
      onewayDirection: VehicleConfig.onewayDirection(tags),
      tags: tags,
    );
  }
}
