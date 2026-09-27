import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/simulation_constants.dart';
import '../models/road_segment.dart';

/// Fetch failure after every configured endpoint has been tried.
class RoadDataUnavailable implements Exception {
  RoadDataUnavailable(this.message);

  final String message;

  @override
  String toString() => 'RoadDataUnavailable: $message';
}

/// Fetches raw OSM road data for a bounding box from the Overpass API
/// (spec §7 — road network source chosen by the user: Overpass local graph).
///
/// The response contains ways with inline geometry + tags; connectivity is
/// reconstructed in [RoadGraph] from the exact node coordinates the geometry
/// carries (Overpass omits the `nodes` id list with `out geom`).
class RoutingService {
  RoutingService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Endpoints tried in order until one answers successfully.
  final List<String> endpoints = List.of(SimulationConstants.overpassEndpoints);

  /// Downloads every `highway=*` way intersecting [southWest]..[northEast].
  Future<List<RoadSegment>> fetchRoadCell({
    required double south,
    required double west,
    required double north,
    required double east,
  }) async {
    final query = '[out:json][timeout:25];'
        'way["highway"]($south,$west,$north,$east);'
        'out geom tags;';

    Object? lastError;
    for (final endpoint in endpoints) {
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          if (attempt > 0) {
            await Future<void>.delayed(Duration(seconds: attempt + 1));
          }
          return await _post(endpoint, query);
        } catch (e) {
          lastError = e;
        }
      }
    }
    throw RoadDataUnavailable('Overpass unreachable: $lastError');
  }

  Future<List<RoadSegment>> _post(String endpoint, String query) async {
    final response = await _client
        .post(
          Uri.parse(endpoint),
          headers: <String, String>{
            'User-Agent': SimulationConstants.overpassUserAgent,
            'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8',
          },
          body: <String, String>{'data': query},
        )
        .timeout(const Duration(seconds: 40));

    if (response.statusCode != 200) {
      throw RoadDataUnavailable(
        'HTTP ${response.statusCode} from $endpoint',
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw RoadDataUnavailable('Malformed Overpass response');
    }

    final elements = decoded['elements'];
    if (elements is! List) return <RoadSegment>[];

    final segments = <RoadSegment>[];
    for (final element in elements) {
      if (element is! Map) continue;
      final segment = RoadSegment.fromOverpassWay(
        Map<String, dynamic>.from(element),
      );
      if (segment != null) segments.add(segment);
    }
    return segments;
  }

  void dispose() {
    _client.close();
  }
}
