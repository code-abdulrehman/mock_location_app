import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../config/simulation_constants.dart';
import '../models/simulated_location.dart';
import '../models/vehicle_type.dart';
import '../services/road_matching_service.dart';

/// Directional control inputs (spec §6 game controls).
enum Control { forward, backward, left, right }

/// Frame-driven vehicle movement constrained to the loaded road graph
/// (spec §6, §7).
///
/// Design:
///  - a periodic ~16 ms timer advances the vehicle along half-edges; this
///    loop is independent of the publish interval (spec §6);
///  - speed ramps between standstill and the configured target with a
///    real-world feel (accel/decel constants);
///  - [Control.left]/[Control.right] while moving queue a turn for the next
///    junction; while standing they rotate the vehicle in place;
///  - no road data or no candidates => hold position (never free-float).
class MovementController {
  MovementController({
    required this.network,
    required this.currentFix,
    required this.emitFix,
    required this.engineActive,
    required this.vehicle,
    required this.targetSpeedKmh,
    required this.onArrived,
  });

  final RoadNetwork network;

  /// Injected reads of the owning SimulationController's live state.
  final SimulatedLocation Function() currentFix;
  final void Function(SimulatedLocation fix) emitFix;
  final bool Function() engineActive;
  final VehicleType Function() vehicle;
  final double Function() targetSpeedKmh;
  final void Function(LatLng destination) onArrived;

  static const double stationaryTurnRateDegrees = 60;
  static const Duration tickInterval = Duration(milliseconds: 16);

  // ---------------------------------------------------------------- controls
  bool forwardPressed = false;
  bool backwardPressed = false;
  bool leftPressed = false;
  bool rightPressed = false;

  /// Controls that have a usable road direction right now: forward/backward
  /// need drivable road under/ahead of the vehicle, left/right need a road
  /// branching at the next junction (spec §6: no road, no movement — the
  /// UI greys the button out instead of failing silently). With no road
  /// anchored yet (data still loading, off-road) everything stays enabled
  /// so the driver is never locked out.
  final ValueNotifier<Set<Control>> availableControls =
      ValueNotifier<Set<Control>>(const {
    Control.forward,
    Control.backward,
    Control.left,
    Control.right,
  });

  // ---------------------------------------------------------------- movement
  HalfEdge? _edge;
  double _t = 0;
  LatLng? position;
  double heading = 0;
  double speedMps = 0;
  TurnDirection? _pendingTurn;
  bool _committedBackward = false;

  Timer? _ticker;
  final Stopwatch _clock = Stopwatch()..start();
  Duration _lastTick = Duration.zero;

  // --------------------------------------------------------------- autopilot
  LatLng? destination;
  List<HalfEdge>? _path;
  int _pathIndex = 0;
  double _endT = 1;

  /// Human-readable status for overlays: loading / autopilot errors.
  /// Never set for ordinary off-road driving — the user may drive freely
  /// without a route and no error box should appear (user request).
  final ValueNotifier<String?> statusMessage = ValueNotifier<String?>(null);

  // ------------------------------------------------------------------ state

  bool get autopilotActive => _path != null;
  bool get isMoving => speedMps > 0.05;
  bool get hasRoadEdge => _edge != null;
  double get progressT => _t;
  HalfEdge? get currentEdge => _edge;

  // ------------------------------------------------------------- lifecycle

  void startTicker() {
    if (_ticker != null) return;
    _lastTick = _clock.elapsed;
    _ticker = Timer.periodic(tickInterval, (_) {
      final now = _clock.elapsed;
      var dt = (now - _lastTick).inMicroseconds / 1e6;
      _lastTick = now;
      if (dt > 0.1) dt = 0.1; // clamp long suspensions
      if (dt <= 0) return;
      if (!engineActive()) {
        stopTicker();
        return;
      }
      debugTick(dt);
    });
  }

  void stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  /// Clears movement state on a full stop; the destination pin is kept so a
  /// later run can reuse it.
  void reset() {
    stopTicker();
    _edge = null;
    _t = 0;
    speedMps = 0;
    _pendingTurn = null;
    _committedBackward = false;
    _path = null;
    _pathIndex = 0;
    forwardPressed = false;
    backwardPressed = false;
    leftPressed = false;
    rightPressed = false;
    statusMessage.value = null;
    _recomputeAvailableControls();
  }

  // ----------------------------------------------------------------- input

  void press(Control control) {
    if (!availableControls.value.contains(control)) return;
    switch (control) {
      case Control.forward:
        forwardPressed = true;
      case Control.backward:
        backwardPressed = true;
      case Control.left:
        leftPressed = true;
        if (speedMps >= 0.5) _pendingTurn = TurnDirection.left;
      case Control.right:
        rightPressed = true;
        if (speedMps >= 0.5) _pendingTurn = TurnDirection.right;
    }
    // Manual input takes over from autopilot (spec: user override).
    if (autopilotActive) cancelAutopilot();
  }

  void release(Control control) {
    switch (control) {
      case Control.forward:
        forwardPressed = false;
      case Control.backward:
        backwardPressed = false;
      case Control.left:
        leftPressed = false;
      case Control.right:
        rightPressed = false;
    }
  }

  void releaseAll() {
    forwardPressed = false;
    backwardPressed = false;
    leftPressed = false;
    rightPressed = false;
  }

  /// Recomputes [availableControls] from the anchored road. Only publishes
  /// when the set actually changed so widgets are not rebuilt every tick.
  void _recomputeAvailableControls() {
    const all = {
      Control.forward,
      Control.backward,
      Control.left,
      Control.right,
    };
    final edge = _edge;
    Set<Control> next;
    if (edge == null) {
      next = all;
    } else {
      final vehicleType = vehicle();
      // Exits at the end of the current segment (the only place a turn can
      // happen), minus the U-turn back where we came from.
      final options = network.graph
          .outgoingFrom(edge.toKey, vehicleType)
          .where((e) =>
              !(identical(e.segment, edge.segment) &&
                  e.fromIdx == edge.toIdx &&
                  e.toIdx == edge.fromIdx))
          .toList();
      final bearing = edge.bearingDeg;
      final onSegment = _t < 1 - 1e-9;
      next = {
        if (onSegment ||
            options.any((e) =>
                classifyTurn(bearing, e.bearingDeg) == TurnDirection.forward))
          Control.forward,
        if (_committedBackward || edge.reverse.usableBy(vehicleType))
          Control.backward,
        if (options.any((e) =>
            classifyTurn(bearing, e.bearingDeg) == TurnDirection.left))
          Control.left,
        if (options.any((e) =>
            classifyTurn(bearing, e.bearingDeg) == TurnDirection.right))
          Control.right,
      };
    }
    final current = availableControls.value;
    if (current.length == next.length && current.containsAll(next)) return;
    availableControls.value = next;
  }

  // ----------------------------------------------------------------- sync

  /// Re-anchors the vehicle to a (possibly new) fix: exact coordinates are
  /// honored first, then a road re-snap within [SimulationConstants.snapRadiusMeters]
  /// keeps the vehicle on the graph without teleporting (spec §7).
  void syncTo(SimulatedLocation fix) {
    cancelAutopilot();
    speedMps = 0;
    _pendingTurn = null;
    _committedBackward = false;
    position = LatLng(fix.latitude, fix.longitude);
    heading = fix.bearing;
    _edge = null;
    _t = 0;

    final projection =
        network.graph.project(position!, vehicle());
    if (projection != null) {
      _edge = projection.edge;
      _t = projection.t;
      position = projection.point;
      heading = projection.edge.bearingDeg;
      statusMessage.value = null;
    } else {
      // Off-road is a normal state now: no error box, just drive freely.
      statusMessage.value = null;
    }
    _recomputeAvailableControls();
  }

  /// The allowed road set changed (vehicle switch): re-project in place,
  /// never teleporting (spec §7). A running autopilot is dropped because its
  /// path may be unusable for the new vehicle.
  void onVehicleChanged() {
    cancelAutopilot();
    speedMps = 0;
    _pendingTurn = null;
    _committedBackward = false;
    if (position == null) return;
    final projection = network.graph.project(position!, vehicle());
    if (projection != null) {
      _edge = projection.edge;
      _t = projection.t;
      position = projection.point;
      heading = projection.edge.bearingDeg;
      statusMessage.value = null;
    } else {
      _edge = null;
      statusMessage.value = null;
    }
    _recomputeAvailableControls();
  }

  // -------------------------------------------------------------- autopilot

  void setDestination(LatLng value) {
    destination = value;
  }

  void clearDestination() {
    destination = null;
    cancelAutopilot();
  }

  void cancelAutopilot() {
    _path = null;
    _pathIndex = 0;
    if (statusMessage.value == 'Driving to destination…') {
      statusMessage.value = null;
    }
  }

  /// Plans and starts a road-following run to [dest] (spec: autopilot).
  ///
  /// Fetches any missing cells along the corridor first; fails loudly (no
  /// free movement) when the destination is off-road or disconnected.
  Future<bool> startAutopilot(LatLng dest) async {
    final origin = position ?? _latLngOf(currentFix());
    statusMessage.value = 'Loading road data…';

    // Cover origin, destination and the corridor between them.
    const pad = SimulationConstants.roadCellDegrees * 0.5;
    await network.ensureCellsInBounds(
      south: math.min(origin.latitude, dest.latitude) - pad,
      west: math.min(origin.longitude, dest.longitude) - pad,
      north: math.max(origin.latitude, dest.latitude) + pad,
      east: math.max(origin.longitude, dest.longitude) + pad,
    );

    final plan = network.graph.plan(
      start: origin,
      goal: dest,
      vehicle: vehicle(),
    );
    if (plan == null) {
      final error = network.lastError;
      statusMessage.value = error != null
          ? 'Road data unavailable — autopilot paused'
          : 'No road path to destination';
      return false;
    }

    destination = dest;
    _path = plan.edges;
    _pathIndex = 0;
    _endT = plan.endT;
    _edge = plan.edges.first;
    _t = plan.startT;
    _committedBackward = false;
    _pendingTurn = null;
    speedMps = 0;
    final projected = lerpLatLng(_edge!.from, _edge!.to, _t);
    position = projected;
    heading = _edge!.bearingDeg;
    statusMessage.value = 'Driving to destination…';
    _recomputeAvailableControls();
    startTicker();
    return true;
  }

  void _arrive() {
    speedMps = 0;
    final dest = destination;
    _path = null;
    _pathIndex = 0;
    releaseAll();
    statusMessage.value = null;
    _emitCurrent();
    if (dest != null) onArrived(dest);
  }

  // ------------------------------------------------------------------ tick

  /// Advances the simulation by [dt] seconds. Public so tests can drive the
  /// engine deterministically without waiting on real timers.
  void debugTick(double dt) {
    if (!engineActive()) return;
    final vehicleType = vehicle();

    if (_edge == null) {
      _tryAttachToRoad(vehicleType);
      if (_edge == null) {
        // No road: the driver still moves (dead-reckoning on the current
        // heading) — free driving without any route, no error box.
        _freeTick(dt);
        return;
      }
    }

    // Direction adoption (forward/backward flip, respecting oneway).
    final wantBackward = backwardPressed && !forwardPressed;
    if (wantBackward != _committedBackward) {
      final edge = _edge!;
      if (wantBackward ? edge.reverse.usableBy(vehicleType)
          : edge.usableBy(vehicleType)) {
        _edge = wantBackward ? edge.reverse : edge.reverse.reverse;
        _t = 1 - _t;
        _committedBackward = wantBackward;
      } else if (wantBackward) {
        // Cannot back up against a one-way: hold.
        _applySpeed(dt, 0);
        _emitCurrent();
        return;
      }
    }

    final anyDrive =
        forwardPressed || backwardPressed || autopilotActive;
    final baseSpeed = targetSpeedKmh() / 3.6;
    final target = !anyDrive
        ? 0.0
        : (_committedBackward
            ? baseSpeed * SimulationConstants.backwardSpeedFactor
            : baseSpeed);
    _applySpeed(dt, target);

    if (!isMoving && !anyDrive) {
      // Standing: steering rotates the vehicle in place (position frozen).
      if (leftPressed != rightPressed) {
        heading = (heading +
                (rightPressed ? 1 : -1) * stationaryTurnRateDegrees * dt) %
            360;
        if (heading < 0) heading += 360;
      }
      _emitCurrent();
      return;
    }

    // Advance along the polyline.
    var edge = _edge!;
    var t = _t;
    var remaining = speedMps * dt;
    var guard = 0;

    while (remaining > 0 && guard++ < 64) {
      var maxT = 1.0;
      final onLastPathEdge = autopilotActive &&
          _path != null &&
          _pathIndex == _path!.length - 1;
      if (onLastPathEdge) maxT = _endT;

      if (t < maxT) {
        final available = (maxT - t) * edge.lengthMeters;
        if (remaining < available) {
          t += remaining / edge.lengthMeters;
          remaining = 0;
        } else {
          remaining -= available;
          t = maxT;
        }
      }

      if (t < maxT - 1e-9 || remaining <= 0) continue;

      // Reached the end of this run (node, or the autopilot's final stop).
      if (onLastPathEdge) {
        t = maxT;
        break;
      }
      final next = _nextEdge(edge, vehicleType);
      if (next == null) {
        // Dead end or path exhausted: hold at the node.
        speedMps = 0;
        break;
      }
      edge = next;
      t = 0;
      if (autopilotActive) _pathIndex++;
    }

    _edge = edge;
    _t = t;
    position = lerpLatLng(edge.from, edge.to, t);
    if (isMoving) heading = edge.bearingDeg;

    _maybePrefetch();

    if (autopilotActive) {
      final dest = destination;
      if (dest != null && position != null) {
        final distance = haversineMeters(position!, dest);
        final done = _path != null && _pathIndex >= _path!.length - 1;
        if (distance <= SimulationConstants.arrivalRadiusMeters ||
            (done && distance <= SimulationConstants.arrivalRadiusMeters * 2)) {
          _arrive();
          return;
        }
      }
    }

    _emitCurrent();
  }

  /// No road anchor (empty graph or further than the snap radius): the
  /// vehicle drives by dead-reckoning on its current heading so the user can
  /// move anywhere without a route (user request: free off-road driving).
  /// Every tick still tries `_tryAttachToRoad` first, so a road that comes
  /// back into range re-anchors the vehicle automatically and normal
  /// road-constrained driving resumes from the snapped position.
  void _freeTick(double dt) {
    final origin = position;
    // A (0, 0) fix is the "no GPS fix" sentinel: never invent a position.
    if (origin == null ||
        (origin.latitude == 0 && origin.longitude == 0)) {
      speedMps = 0;
      _recomputeAvailableControls();
      return;
    }

    final anyDrive = forwardPressed || backwardPressed;
    final goingBackward = backwardPressed && !forwardPressed;
    final baseSpeed = targetSpeedKmh() / 3.6;
    final target = !anyDrive
        ? 0.0
        : (goingBackward
            ? baseSpeed * SimulationConstants.backwardSpeedFactor
            : baseSpeed);
    _applySpeed(dt, target);

    if (!isMoving && !anyDrive) {
      // Standing: steering rotates in place (same feel as on a road).
      if (leftPressed != rightPressed) {
        heading = (heading +
                (rightPressed ? 1 : -1) * stationaryTurnRateDegrees * dt) %
            360;
        if (heading < 0) heading += 360;
      }
      _emitCurrent();
      return;
    }

    if (isMoving) {
      // Steering while rolling curves the free trajectory.
      if (leftPressed != rightPressed) {
        heading = (heading +
                (rightPressed ? 1 : -1) * stationaryTurnRateDegrees * dt) %
            360;
        if (heading < 0) heading += 360;
      }
      final bearing = (goingBackward ? heading + 180 : heading) % 360;
      final radians = bearing * math.pi / 180;
      final meters = speedMps * dt;
      final latDeg = meters * math.cos(radians) / 110540.0;
      final cosLat =
          math.max(math.cos(origin.latitude * math.pi / 180), 1e-6);
      final lonDeg = meters * math.sin(radians) / (111320.0 * cosLat);
      position = LatLng(
        origin.latitude + latDeg,
        origin.longitude + lonDeg,
      );
    }

    // A stale turn picked up off-road must not fire when a road re-attaches.
    _pendingTurn = null;
    _emitCurrent();
  }

  void _applySpeed(double dt, double target) {
    final vehicleType = vehicle();
    if (target > speedMps) {
      final rate = SimulationConstants.accelerationMps2[vehicleType]!;
      speedMps = math.min(target, speedMps + rate * dt);
    } else if (target < speedMps) {
      final rate = SimulationConstants.decelerationMps2[vehicleType]!;
      speedMps = math.max(target, speedMps - rate * dt);
    }
  }

  void _tryAttachToRoad(VehicleType vehicleType) {
    final origin = position ?? _latLngOf(currentFix());
    if (origin.latitude == 0 && origin.longitude == 0) return;
    position = origin;

    final projection = network.graph.project(origin, vehicleType);
    if (projection != null) {
      _edge = projection.edge;
      _t = projection.t;
      position = projection.point;
      heading = projection.edge.bearingDeg;
      _committedBackward = false;
      statusMessage.value = null;
      return;
    }
    unawaited(network.ensureCellAt(origin));
  }

  HalfEdge? _nextEdge(HalfEdge incoming, VehicleType vehicleType) {
    if (autopilotActive) {
      final nextIdx = _pathIndex + 1;
      if (_path == null || nextIdx >= _path!.length) return null;
      final next = _path![nextIdx];
      if (next.fromKey != incoming.toKey) return null; // broken plan
      return next;
    }

    final options = network.graph
        .outgoingFrom(incoming.toKey, vehicleType)
        .where((e) =>
            !(identical(e.segment, incoming.segment) &&
                e.fromIdx == incoming.toIdx &&
                e.toIdx == incoming.fromIdx))
        .toList();
    if (options.isEmpty) return null;

    final wanted = _pendingTurn;
    if (wanted != null) {
      _pendingTurn = null;
      final matches = options
          .where((e) =>
              classifyTurn(incoming.bearingDeg, e.bearingDeg) == wanted)
          .toList();
      if (matches.isNotEmpty) return _straightest(incoming, matches);
    }
    // Default: continue as straight as possible (T-junctions included).
    return _straightest(incoming, options);
  }

  HalfEdge _straightest(HalfEdge incoming, List<HalfEdge> options) {
    var best = options.first;
    var bestDelta = double.infinity;
    for (final edge in options) {
      final delta =
          signedBearingDelta(incoming.bearingDeg, edge.bearingDeg).abs();
      if (delta < bestDelta) {
        bestDelta = delta;
        best = edge;
      }
    }
    return best;
  }

  void _maybePrefetch() {
    final origin = position;
    if (origin == null) return;
    const pad = SimulationConstants.prefetchMarginMeters / 111320;
    unawaited(network.ensureCellsInBounds(
      south: origin.latitude - pad,
      west: origin.longitude - pad,
      north: origin.latitude + pad,
      east: origin.longitude + pad,
      maxCells: 4,
    ));
  }

  void _emitCurrent() {
    _recomputeAvailableControls();
    final pos = position;
    if (pos == null) return;
    emitFix(SimulatedLocation(
      latitude: pos.latitude,
      longitude: pos.longitude,
      speedMps: speedMps,
      bearing: heading,
      vehicleType: vehicle(),
    ));
  }

  static LatLng _latLngOf(SimulatedLocation fix) =>
      LatLng(fix.latitude, fix.longitude);
}
