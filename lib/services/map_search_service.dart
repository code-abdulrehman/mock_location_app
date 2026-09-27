import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart';

/// One forward-geocoding hit shown in the search dropdown.
class MapSearchResult {
  const MapSearchResult({
    required this.title,
    required this.subtitle,
    required this.latLng,
  });

  /// Short name — first comma segment of the OSM display name, or the
  /// coordinate pair itself for direct "lat, long" input.
  final String title;

  /// Remaining address parts, or a label like "Coordinates".
  final String subtitle;

  final LatLng latLng;
}

/// Place search for the map's search bar (user request: "Google Maps style
/// dropdown"). Name queries go to the free OSM Nominatim endpoint (no API
/// key); a direct "lat, long" query resolves locally without network.
class MapSearchService {
  MapSearchService._();

  static final RegExp _coordinatePattern = RegExp(
    r'^\s*(-?\d{1,3}(?:\.\d+)?)\s*[,;\s]\s*(-?\d{1,3}(?:\.\d+)?)\s*$',
  );

  /// Parses "24.8607, 67.0011" / "24.8607 67.0011" style input; returns null
  /// when the query is not a coordinate pair or the values are out of range.
  static LatLng? parseCoordinates(String query) {
    final match = _coordinatePattern.firstMatch(query);
    if (match == null) return null;
    final lat = double.tryParse(match.group(1)!);
    final lng = double.tryParse(match.group(2)!);
    if (lat == null || lng == null) return null;
    if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return null;
    return LatLng(lat, lng);
  }

  /// Resolves [query] to up to 6 dropdown entries. Coordinate input is
  /// answered locally; anything else is a single Nominatim HTTP request
  /// (its usage policy requires a descriptive User-Agent).
  static Future<List<MapSearchResult>> search(
    String query, {
    http.Client? client,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final coordinates = parseCoordinates(trimmed);
    if (coordinates != null) {
      return [
        MapSearchResult(
          title:
              '${coordinates.latitude.toStringAsFixed(4)}, '
              '${coordinates.longitude.toStringAsFixed(4)}',
          subtitle: 'Coordinates',
          latLng: coordinates,
        ),
      ];
    }

    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': trimmed,
      'format': 'jsonv2',
      'limit': '6',
    });
    final headers = const {
      'User-Agent': 'MockLocationTester/1.0 (location override app)',
    };
    final response = client != null
        ? await client.get(uri, headers: headers)
        : await http.get(uri, headers: headers);
    if (response.statusCode != 200) {
      throw http.ClientException('Nominatim returned ${response.statusCode}');
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! List) return const [];

    final results = <MapSearchResult>[];
    for (final raw in decoded) {
      if (raw is! Map) continue;
      final lat = double.tryParse('${raw['lat']}');
      final lng = double.tryParse('${raw['lon']}');
      if (lat == null || lng == null) continue;
      final fullName = '${raw['display_name'] ?? ''}'.trim();
      if (fullName.isEmpty) continue;
      final comma = fullName.indexOf(',');
      final title = comma > 0 ? fullName.substring(0, comma).trim() : fullName;
      final subtitle =
          comma > 0 ? fullName.substring(comma + 1).trim() : 'Place';
      results.add(
        MapSearchResult(
          title: title,
          subtitle: subtitle,
          latLng: LatLng(lat, lng),
        ),
      );
    }
    return results;
  }
}
