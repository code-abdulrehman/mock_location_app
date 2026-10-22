import 'dart:io';
import 'dart:math' as math;

import 'package:maplibre_gl/maplibre_gl.dart';

import '../config/simulation_constants.dart';
import '../models/road_segment.dart';
import '../models/vehicle_config.dart';
import '../models/vehicle_type.dart';
import 'routing_service.dart';

// ---------------------------------------------------------------- geo helpers

const double _earthRadiusMeters = 6371000;

double haversineMeters(LatLng a, LatLng b) {
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLon = (b.longitude - a.longitude) * math.pi / 180;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1) * math.cos(lat2) * math.sin(dLon / 2) * math.sin(dLon / 2);
  return 2 * _earthRadiusMeters * math.asin(math.min(1, math.sqrt(h)));
}

/// Initial bearing from [from] to [to], degrees clockwise from north (0..360).
double initialBearing(LatLng from, LatLng to) {
  final lat1 = from.latitude * math.pi / 180;
  final lat2 = to.latitude * math.pi / 180;
  final dLon = (to.longitude - from.longitude) * math.pi / 180;
  final y = math.sin(dLon) * math.cos(lat2);
  final x = math.cos(lat1) * math.sin(lat2) -
      math.sin(lat1) * math.cos(lat2) * math.cos(dLon);
  final deg = math.atan2(y, x) * 180 / math.pi;
  return (deg + 360) % 360;
}

LatLng lerpLatLng(LatLng a, LatLng b, double t) => LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );

/// Signed difference [to] - [from] normalized to (-180, 180].
/// Negative = counter-clockwise (a left turn), positive = right.
double signedBearingDelta(double from, double to) {
  var delta = (to - from) % 360;
  if (delta > 180) delta -= 360;
  if (delta <= -180) delta += 360;
  return delta;
}

/// OSM node identity from exact coordinates (Overpass emits identical
/// coordinates for a shared node, which is what stitches ways together).
String nodeKey(LatLng p) =>
    '${p.latitude.toStringAsFixed(7)},${p.longitude.toStringAsFixed(7)}';

LatLng nodeCoord(String key) {
  final comma = key.indexOf(',');
  return LatLng(
    double.parse(key.substring(0, comma)),
    double.parse(key.substring(comma + 1)),
  );
}

// ------------------------------------------------------------ turn selection

enum TurnDirection { left, forward, right, backward }

/// Classifies a candidate heading relative to the incoming travel direction
/// (spec §7): |delta| <= 25 forward, >= 155 backward, else left/right.
TurnDirection classifyTurn(double incomingBearing, double outgoingBearing) {
  final delta = signedBearingDelta(incomingBearing, outgoingBearing);
  if (delta.abs() <= 25) return TurnDirection.forward;
  if (delta.abs() >= 155) return TurnDirection.backward;
  return delta < 0 ? TurnDirection.left : TurnDirection.right;
}

// ----------------------------------------------------------------- half edge

/// One directed traversal of a single segment point-to-point run.
///
/// OSM geometry order defines the way's forward direction, which is what
/// `oneway=*` refers to: a forward half-edge follows the point order, a
/// backward half-edge runs against it.
class HalfEdge {
  HalfEdge(this.segment, this.fromIdx, this.toIdx);

  final RoadSegment segment;
  final int fromIdx;
  final int toIdx;

  bool get isForward => fromIdx < toIdx;

  LatLng get from => segment.points[fromIdx];
  LatLng get to => segment.points[toIdx];

  String get fromKey => nodeKey(from);
  String get toKey => nodeKey(to);

  late final double lengthMeters = haversineMeters(from, to);
  late final double bearingDeg = initialBearing(from, to);

  HalfEdge get reverse => HalfEdge(segment, toIdx, fromIdx);

  bool sameAs(HalfEdge other) =>
      identical(segment, other.segment) &&
      fromIdx == other.fromIdx &&
      toIdx == other.toIdx;

  /// Whether [vehicle] may traverse this edge right now (access rules +
  /// oneway direction; spec §7).
  bool usableBy(VehicleType vehicle) {
    if (!segment.allows(vehicle)) return false;
    if (!VehicleConfig.of(vehicle).respectsOneway) return true;
    final dir = segment.onewayDirection;
    if (dir == 0) return true;
    return dir == 1 ? isForward : !isForward;
  }

  @override
  String toString() =>
      'HalfEdge(w${segment.wayId} $fromIdx->$toIdx, brg '
      '${bearingDeg.toStringAsFixed(0)})';
}

/// Result of projecting a coordinate onto the nearest usable road.
class EdgeProjection {
  const EdgeProjection({
    required this.edge,
    required this.t,
    required this.point,
    required this.distanceMeters,
  });

  final HalfEdge edge;

  /// Fraction along `edge.from -> edge.to` (0..1).
  final double t;
  final LatLng point;
  final double distanceMeters;
}

/// A planned route: the edges to traverse, with partial entry/exit on the
/// first/last edge (the vehicle joins the road mid-way).
class PathPlan {
  PathPlan({
    required this.edges,
    required this.startT,
    required this.endT,
  });

  final List<HalfEdge> edges;
  final double startT;
  final double endT;
}

/// Polyline for a [PathPlan]: partial entry on the first edge, every
/// junction vertex in between, partial exit on the last edge — used for the
/// on-map route preview (spec §10).
List<LatLng> planPolyline(PathPlan plan) {
  final edges = plan.edges;
  final points = <LatLng>[];
  for (var i = 0; i < edges.length; i++) {
    final edge = edges[i];
    if (i == 0) {
      points.add(lerpLatLng(edge.from, edge.to, plan.startT));
    }
    if (i == edges.length - 1) {
      points.add(lerpLatLng(edge.from, edge.to, plan.endT));
    } else {
      points.add(edge.to);
    }
  }
  return points;
}

// ---------------------------------------------------------------- road graph

/// In-memory road graph built from [RoadSegment]s of all loaded cells.
///
/// Connectivity comes from exact shared node coordinates (interior geometry
/// points included, so T-junctions stitch correctly while parallel but
/// disconnected roads never false-join — spec §7).
class RoadGraph {
  final Map<String, List<HalfEdge>> _outgoing = <String, List<HalfEdge>>{};
  final Map<String, LatLng> _nodes = <String, LatLng>{};
  final Map<int, RoadSegment> _segments = <int, RoadSegment>{};

  int get segmentCount => _segments.length;
  int get nodeCount => _nodes.length;
  bool get isEmpty => _segments.isEmpty;

  void addSegments(Iterable<RoadSegment> segments) {
    for (final segment in segments) {
      // The same way can arrive from several cells; Overpass returns full
      // way geometry, so any copy is equivalent. Keep the richest copy.
      final existing = _segments[segment.wayId];
      if (existing != null && existing.points.length >= segment.points.length) {
        continue;
      }
      if (existing != null) _removeSegment(existing);
      _segments[segment.wayId] = segment;

      for (final point in segment.points) {
        _nodes[nodeKey(point)] = point;
      }
      for (var i = 0; i < segment.points.length - 1; i++) {
        _outgoingFor(nodeKey(segment.points[i])).add(HalfEdge(segment, i, i + 1));
        _outgoingFor(nodeKey(segment.points[i + 1]))
            .add(HalfEdge(segment, i + 1, i));
      }
    }
  }

  List<HalfEdge> _outgoingFor(String key) =>
      _outgoing.putIfAbsent(key, () => <HalfEdge>[]);

  void _removeSegment(RoadSegment segment) {
    for (var i = 0; i < segment.points.length - 1; i++) {
      _removeFrom(nodeKey(segment.points[i]), segment, i, i + 1);
      _removeFrom(nodeKey(segment.points[i + 1]), segment, i + 1, i);
    }
    _segments.remove(segment.wayId);
  }

  void _removeFrom(String key, RoadSegment segment, int from, int to) {
    final list = _outgoing[key];
    if (list == null) return;
    list.removeWhere(
      (e) =>
          identical(e.segment, segment) && e.fromIdx == from && e.toIdx == to,
    );
  }

  /// Edges leaving [nodeKey] that [vehicle] may use.
  List<HalfEdge> outgoingFrom(String nodeKey, VehicleType vehicle) {
    final list = _outgoing[nodeKey];
    if (list == null) return const <HalfEdge>[];
    return list.where((e) => e.usableBy(vehicle)).toList();
  }

  bool isNodeLoaded(String key) => _outgoing.containsKey(key);

  // ------------------------------------------------------------------ query

  /// Nearest point on any road [vehicle] may use, within [maxMeters].
  EdgeProjection? project(LatLng position, VehicleType vehicle,
      {double maxMeters = SimulationConstants.snapRadiusMeters}) {
    EdgeProjection? best;
    for (final edges in _outgoing.values) {
      for (final edge in edges) {
        if (!edge.usableBy(vehicle)) continue;
        final projection = _projectOnEdge(position, edge);
        if (projection == null) continue;
        if (best == null || projection.distanceMeters < best.distanceMeters) {
          best = projection;
        }
      }
    }
    if (best != null && best.distanceMeters > maxMeters) return null;
    return best;
  }

  EdgeProjection? _projectOnEdge(LatLng position, HalfEdge edge) {
    final a = edge.from;
    final b = edge.to;
    // Local flat-earth projection is accurate at these (sub-100 m) scales;
    // point A is the local origin (0, 0).
    final latRef = a.latitude * math.pi / 180;
    final bx = (b.longitude - a.longitude) * 111320 * math.cos(latRef);
    final by = (b.latitude - a.latitude) * 110540;
    final px = (position.longitude - a.longitude) * 111320 * math.cos(latRef);
    final py = (position.latitude - a.latitude) * 110540;

    final lengthSquared = bx * bx + by * by;
    if (lengthSquared == 0) return null;
    var t = (px * bx + py * by) / lengthSquared;
    t = t.clamp(0.0, 1.0);
    final point = lerpLatLng(a, b, t);
    return EdgeProjection(
      edge: edge,
      t: t,
      point: point,
      distanceMeters: haversineMeters(position, point),
    );
  }

  // -------------------------------------------------------------------- A*

  /// Shortest road path from [start] to [goal] for [vehicle].
  ///
  /// Returns null when either end is off-road or the graph holds no
  /// connection (spec §7: never invent movement — no path, no drive).
  PathPlan? plan({
    required LatLng start,
    required LatLng goal,
    required VehicleType vehicle,
  }) {
    final startProjection = project(start, vehicle);
    final goalProjection = project(goal, vehicle);
    if (startProjection == null || goalProjection == null) return null;

    // Both ends on the same physical edge: drive straight along it in the
    // direction that contains the goal (or fail on a one-way mismatch).
    if (_samePhysicalEdge(startProjection.edge, goalProjection.edge)) {
      if (goalProjection.t >= startProjection.t &&
          startProjection.edge.usableBy(vehicle)) {
        return PathPlan(
          edges: [startProjection.edge],
          startT: startProjection.t,
          endT: goalProjection.t,
        );
      }
      if (goalProjection.t < startProjection.t &&
          startProjection.edge.reverse.usableBy(vehicle)) {
        return PathPlan(
          edges: [startProjection.edge.reverse],
          startT: 1 - startProjection.t,
          endT: 1 - goalProjection.t,
        );
      }
      return null;
    }

    // Start options: continue forward on the current edge or reverse it.
    final startOptions = <HalfEdge, double>{
      if (startProjection.edge.usableBy(vehicle))
        startProjection.edge: startProjection.t,
      if (startProjection.edge.reverse.usableBy(vehicle))
        startProjection.edge.reverse: 1 - startProjection.t,
    };

    // Exit options: enter the goal edge from either endpoint, then drive the
    // final partial run to the projection point.
    final goalEdge = goalProjection.edge;
    final gt = goalProjection.t;
    final exitOptions = <(HalfEdge, double)>[
      (goalEdge, gt), // enter fromKey -> drive to projection
      (goalEdge.reverse, 1 - gt), // enter toKey -> drive to projection
    ];

    PathPlan? best;
    var bestCost = double.infinity;

    for (final startEntry in startOptions.entries) {
      final firstEdge = startEntry.key;
      final startT = startEntry.value;
      final fromNode = firstEdge.toKey;

      for (final exit in exitOptions) {
        final exitEdge = exit.$1;
        final endT = exit.$2;
        if (!exitEdge.usableBy(vehicle)) continue;
        if (exitEdge.sameAs(firstEdge)) continue;

        List<HalfEdge> tail;
        if (exitEdge.fromKey == fromNode) {
          tail = const <HalfEdge>[];
        } else {
          final result = _astar(fromNode, exitEdge.fromKey, vehicle);
          if (result == null) continue;
          tail = result;
        }

        final tailCost =
            tail.fold<double>(0, (sum, e) => sum + e.lengthMeters);
        final cost = (1 - startT) * firstEdge.lengthMeters +
            tailCost +
            endT * exitEdge.lengthMeters;
        if (cost < bestCost) {
          bestCost = cost;
          best = PathPlan(
            edges: [firstEdge, ...tail, exitEdge],
            startT: startT,
            endT: endT,
          );
        }
      }
    }
    return best;
  }

  static bool _samePhysicalEdge(HalfEdge a, HalfEdge b) =>
      a.segment.wayId == b.segment.wayId &&
      ((a.fromIdx == b.fromIdx && a.toIdx == b.toIdx) ||
          (a.fromIdx == b.toIdx && a.toIdx == b.fromIdx));

  /// Dijkstra/A* over half-edges; returns the edge sequence (start node to
  /// goal node), excluding the starting edge.
  List<HalfEdge>? _astar(String startNode, String goalNode, VehicleType vehicle) {
    if (startNode == goalNode) return <HalfEdge>[];

    final goalCoord = nodeCoord(goalNode);
    final gScore = <String, double>{startNode: 0};
    final cameFrom = <String, HalfEdge>{};
    final closed = <String>{};
    final heap = _MinHeap();
    heap.push(0, startNode);

    while (heap.isNotEmpty) {
      final current = heap.popSmallest()!;
      if (closed.contains(current)) continue;
      if (current == goalNode) {
        final path = <HalfEdge>[];
        var node = current;
        while (node != startNode) {
          final edge = cameFrom[node];
          if (edge == null) return null;
          path.add(edge);
          node = edge.fromKey;
        }
        return path.reversed.toList();
      }
      closed.add(current);

      final currentG = gScore[current] ?? double.infinity;
      for (final edge in outgoingFrom(current, vehicle)) {
        final neighbor = edge.toKey;
        if (closed.contains(neighbor)) continue;
        final tentative = currentG + edge.lengthMeters;
        if (tentative < (gScore[neighbor] ?? double.infinity)) {
          gScore[neighbor] = tentative;
          cameFrom[neighbor] = edge;
          final heuristic = haversineMeters(nodeCoord(neighbor), goalCoord);
          heap.push(tentative + heuristic, neighbor);
        }
      }
    }
    return null;
  }
}

/// Minimal binary heap of (priority, nodeKey) with lazy duplicate handling.
class _MinHeap {
  final List<(double, String)> _items = <(double, String)>[];

  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;

  void push(double priority, String key) {
    _items.add((priority, key));
    var i = _items.length - 1;
    while (i > 0) {
      final parent = (i - 1) >> 1;
      if (_items[parent].$1 <= _items[i].$1) break;
      final tmp = _items[parent];
      _items[parent] = _items[i];
      _items[i] = tmp;
      i = parent;
    }
  }

  String? popSmallest() {
    if (_items.isEmpty) return null;
    final smallest = _items.first;
    final last = _items.removeLast();
    if (_items.isNotEmpty) {
      _items[0] = last;
      var i = 0;
      while (true) {
        final left = 2 * i + 1;
        final right = 2 * i + 2;
        var smallestIdx = i;
        if (left < _items.length &&
            _items[left].$1 < _items[smallestIdx].$1) {
          smallestIdx = left;
        }
        if (right < _items.length &&
            _items[right].$1 < _items[smallestIdx].$1) {
          smallestIdx = right;
        }
        if (smallestIdx == i) break;
        final tmp = _items[smallestIdx];
        _items[smallestIdx] = _items[i];
        _items[i] = tmp;
        i = smallestIdx;
      }
    }
    return smallest.$2;
  }
}

// ------------------------------------------------------------ road network

/// Cell cache + fetch orchestration: keeps a rolling window of Overpass
/// cells loaded around the vehicle and along autopilot routes (spec §7:
/// local OSM graph with caching).
class RoadNetwork {
  RoadNetwork({RoutingService? routing})
      : _routing = routing ?? RoutingService(),
        graph = RoadGraph();

  final RoutingService _routing;
  final RoadGraph graph;

  final Set<String> _loadedCells = <String>{};
  final Set<String> _inFlight = <String>{};

  /// Cells whose last fetch failed → failure time (epoch ms). Driving
  /// off-road retries the attach every 16 ms tick, so without this backoff a
  /// single unreachable Overpass cell would be re-requested in a storm.
  final Map<String, int> _failedCells = <String, int>{};

  /// How long to wait before retrying a cell that failed to fetch.
  static const int _failedRetryBackoffMs = 30000;

  String? lastError;
  bool get isLoading => _inFlight.isNotEmpty;
  int get loadedCellCount => _loadedCells.length;

  String cellKeyOf(LatLng position) {
    final latIdx = (position.latitude / SimulationConstants.roadCellDegrees).floor();
    final lonIdx = (position.longitude / SimulationConstants.roadCellDegrees).floor();
    return '$latIdx:$lonIdx';
  }

  bool isLoadedAt(LatLng position) => _loadedCells.contains(cellKeyOf(position));

  /// Fetches the cell containing [position] if it is not loaded yet.
  /// Fire-and-forget safe: concurrent calls for the same cell are coalesced.
  Future<void> ensureCellAt(LatLng position) {
    final key = cellKeyOf(position);
    if (_loadedCells.contains(key) || _inFlight.contains(key)) {
      return Future<void>.value();
    }
    return _fetchCell(key);
  }

  /// Fetches every cell intersecting the given bounding box (capped) —
  /// used to cover the corridor between origin and destination.
  Future<void> ensureCellsInBounds({
    required double south,
    required double west,
    required double north,
    required double east,
    int maxCells = 25,
  }) async {
    final cell = SimulationConstants.roadCellDegrees;
    final latMin = (south / cell).floor();
    final latMax = (north / cell).floor();
    final lonMin = (west / cell).floor();
    final lonMax = (east / cell).floor();

    final keys = <String>[];
    for (var lat = latMin; lat <= latMax && keys.length < maxCells; lat++) {
      for (var lon = lonMin; lon <= lonMax && keys.length < maxCells; lon++) {
        final key = '$lat:$lon';
        if (!_loadedCells.contains(key)) keys.add(key);
      }
    }
    await Future.wait(keys.map(_fetchCell));
  }

  Future<void> _fetchCell(String key) async {
    if (_loadedCells.contains(key) || _inFlight.contains(key)) return;
    final failedAt = _failedCells[key];
    if (failedAt != null) {
      if (DateTime.now().millisecondsSinceEpoch - failedAt <
          _failedRetryBackoffMs) {
        return;
      }
      _failedCells.remove(key);
    }
    // Widget tests have no (and must not make) network calls; road data is
    // simply unavailable there and movement drives freely.
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      lastError = 'Road data unavailable in tests';
      _failedCells[key] = DateTime.now().millisecondsSinceEpoch;
      return;
    }
    _inFlight.add(key);
    try {
      final parts = key.split(':');
      final latIdx = int.parse(parts[0]);
      final lonIdx = int.parse(parts[1]);
      final cell = SimulationConstants.roadCellDegrees;
      final segments = await _routing.fetchRoadCell(
        south: latIdx * cell,
        west: lonIdx * cell,
        north: (latIdx + 1) * cell,
        east: (lonIdx + 1) * cell,
      );
      graph.addSegments(segments);
      _loadedCells.add(key);
      _failedCells.remove(key);
      lastError = null;
    } on RoadDataUnavailable catch (e) {
      lastError = e.message;
      _failedCells[key] = DateTime.now().millisecondsSinceEpoch;
    } catch (e) {
      lastError = '$e';
      _failedCells[key] = DateTime.now().millisecondsSinceEpoch;
    } finally {
      _inFlight.remove(key);
    }
  }

  void clear() {
    _loadedCells.clear();
    _inFlight.clear();
    _failedCells.clear();
    lastError = null;
  }
}
