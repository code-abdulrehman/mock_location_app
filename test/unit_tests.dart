import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:mock_location_app/config/simulation_constants.dart';
import 'package:mock_location_app/controllers/movement_controller.dart';
import 'package:mock_location_app/controllers/simulation_controller.dart';
import 'package:mock_location_app/models/road_segment.dart';
import 'package:mock_location_app/models/simulated_location.dart';
import 'package:mock_location_app/models/vehicle_config.dart';
import 'package:mock_location_app/models/vehicle_type.dart';
import 'package:mock_location_app/services/camera_stamp_composer.dart';
import 'package:mock_location_app/services/map_search_service.dart';
import 'package:mock_location_app/services/road_matching_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

RoadSegment segment(
  int wayId,
  List<LatLng> points, {
  Map<String, String> tags = const {'highway': 'residential'},
  int? onewayDirection,
}) {
  final allowed = <VehicleType>{
    for (final vehicle in VehicleType.values)
      if (VehicleConfig.isWayAllowed(tags, vehicle)) vehicle,
  };
  return RoadSegment(
    wayId: wayId,
    name: tags['name'],
    highway: tags['highway'] ?? 'unknown',
    points: points,
    allowedVehicles: allowed,
    onewayDirection: onewayDirection ?? VehicleConfig.onewayDirection(tags),
    tags: tags,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('publish interval (spec §12)', () {
    test('clamps to the hard-coded 500–10000 ms bounds', () {
      expect(SimulationConstants.clampPublishInterval(0), 500);
      expect(SimulationConstants.clampPublishInterval(-100), 500);
      expect(SimulationConstants.clampPublishInterval(999999), 10000);
      expect(SimulationConstants.clampPublishInterval(2500), 2500);
    });

    test('defaults to 2500 ms and all chips are in range', () {
      expect(SimulationConstants.defaultPublishIntervalMs, 2500);
      for (final ms in SimulationConstants.publishIntervalOptionsMs) {
        expect(SimulationConstants.clampPublishInterval(ms), ms);
      }
      expect(SimulationConstants.publishIntervalOptionsMs, hasLength(7));
    });
  });

  group('speed bounds (spec §4)', () {
    test('min < default < max for every vehicle', () {
      for (final vehicle in VehicleType.values) {
        final config = VehicleConfig.of(vehicle);
        expect(config.minSpeedKmh, lessThan(config.defaultSpeedKmh),
            reason: vehicle.name);
        expect(config.defaultSpeedKmh, lessThan(config.maxSpeedKmh),
            reason: vehicle.name);
      }
    });
  });

  group('vehicle access rules (spec §7)', () {
    test('cars cannot use footways, walkers can', () {
      const footway = {'highway': 'footway'};
      expect(VehicleConfig.isWayAllowed(footway, VehicleType.car), isFalse);
      expect(VehicleConfig.isWayAllowed(footway, VehicleType.walking), isTrue);
    });

    test('bicycles may use cycleways', () {
      const cycleway = {'highway': 'cycleway'};
      expect(VehicleConfig.isWayAllowed(cycleway, VehicleType.bicycle), isTrue);
      expect(VehicleConfig.isWayAllowed(cycleway, VehicleType.car), isFalse);
    });

    test('hard-blocked highways are unusable for everyone', () {
      const proposed = {'highway': 'proposed'};
      for (final vehicle in VehicleType.values) {
        expect(VehicleConfig.isWayAllowed(proposed, vehicle), isFalse);
      }
    });

    test('private access blocks motor vehicles', () {
      const service = {'highway': 'service', 'access': 'private'};
      expect(VehicleConfig.isWayAllowed(service, VehicleType.car), isFalse);
      // Generic access deny applies to walkers too…
      expect(VehicleConfig.isWayAllowed(service, VehicleType.walking), isFalse);
      // …unless the vehicle has an explicit allow tag.
      const serviceWithFoot = {
        'highway': 'service',
        'access': 'private',
        'foot': 'yes',
      };
      expect(
        VehicleConfig.isWayAllowed(serviceWithFoot, VehicleType.walking),
        isTrue,
      );
      expect(
        VehicleConfig.isWayAllowed(serviceWithFoot, VehicleType.car),
        isFalse,
      );
    });

    test('oneway direction parsing', () {
      expect(VehicleConfig.onewayDirection({'oneway': 'yes'}), 1);
      expect(VehicleConfig.onewayDirection({'oneway': '-1'}), -1);
      expect(VehicleConfig.onewayDirection({'oneway': 'no'}), 0);
      expect(VehicleConfig.onewayDirection(const {}), 0);
    });
  });

  group('geo helpers + turn classification (spec §6)', () {
    test('haversine distance sanity', () {
      expect(haversineMeters(const LatLng(0, 0), const LatLng(0, 0)), 0);
      expect(
        haversineMeters(const LatLng(0, 0), const LatLng(0.001, 0)),
        closeTo(111.2, 1),
      );
    });

    test('bearing delta wraps around north', () {
      expect(signedBearingDelta(350, 10), closeTo(20, 0.001));
      expect(signedBearingDelta(10, 350), closeTo(-20, 0.001));
    });

    test('turn classification buckets', () {
      expect(classifyTurn(0, 10), TurnDirection.forward);
      expect(classifyTurn(0, -20), TurnDirection.forward);
      expect(classifyTurn(0, 90), TurnDirection.right);
      expect(classifyTurn(0, -90), TurnDirection.left);
      expect(classifyTurn(0, 170), TurnDirection.backward);
      expect(classifyTurn(350, 10), TurnDirection.forward);
    });
  });

  group('Overpass way parsing (spec §7)', () {
    test('parses geometry, tags and access decisions', () {
      final segment = RoadSegment.fromOverpassWay({
        'id': 123,
        'tags': {
          'highway': 'residential',
          'name': 'Main Street',
          'oneway': 'yes',
        },
        'geometry': [
          {'lat': 24.860, 'lon': 67.000},
          {'lat': 24.861, 'lon': 67.000},
        ],
      });
      expect(segment, isNotNull);
      expect(segment!.wayId, 123);
      expect(segment.name, 'Main Street');
      expect(segment.highway, 'residential');
      expect(segment.points, hasLength(2));
      expect(segment.onewayDirection, 1);
      expect(segment.allows(VehicleType.car), isTrue);
      expect(segment.allows(VehicleType.walking), isTrue);
    });

    test('rejects degenerate geometry and unknown ways', () {
      expect(
        RoadSegment.fromOverpassWay({
          'id': 1,
          'geometry': [
            {'lat': 0, 'lon': 0},
          ],
          'tags': {'highway': 'residential'},
        }),
        isNull,
      );
      expect(
        RoadSegment.fromOverpassWay({
          'id': 2,
          'geometry': [
            {'lat': 0, 'lon': 0},
            {'lat': 0, 'lon': 1},
          ],
          'tags': {'highway': 'proposed'},
        }),
        isNull,
      );
      expect(RoadSegment.fromOverpassWay({'geometry': []}), isNull);
    });
  });

  group('road graph routing (spec §7)', () {
    // A plus-shaped junction: horizontal + vertical ways sharing the exact
    // coordinate (0.001, 0) so they stitch, plus an isolated way far away.
    final horizontal = segment(1, const [
      LatLng(0, 0),
      LatLng(0, 0.001),
      LatLng(0, 0.002),
    ]);
    final vertical = segment(2, const [
      LatLng(-0.001, 0.001),
      LatLng(0, 0.001),
      LatLng(0.001, 0.001),
    ]);
    final isolated = segment(3, const [
      LatLng(10, 10),
      LatLng(10.001, 10),
    ]);

    RoadGraph buildGraph() {
      final graph = RoadGraph();
      graph.addSegments([horizontal, vertical, isolated]);
      return graph;
    }

    test('shared coordinates stitch, counts dedupe by way id', () {
      final graph = buildGraph();
      expect(graph.segmentCount, 3);
      expect(graph.isEmpty, isFalse);
      // 5 unique junction nodes (3 + 3, one shared) + 2 isolated = 7.
      expect(graph.nodeCount, 7);
      // Re-adding the same way must not duplicate the graph.
      graph.addSegments([horizontal]);
      expect(graph.segmentCount, 3);
      expect(graph.nodeCount, 7);
    });

    test('project snaps to the nearest usable road within the radius', () {
      final graph = buildGraph();
      final projection = graph.project(const LatLng(0.0001, 0.001),
          VehicleType.car);
      expect(projection, isNotNull);
      expect(projection!.distanceMeters, lessThan(30));
      expect(projection.t, inInclusiveRange(0, 1));
    });

    test('far-away positions do not snap (no teleporting)', () {
      final graph = buildGraph();
      expect(
        graph.project(const LatLng(0.02, 0.02), VehicleType.car),
        isNull,
      );
    });

    test('vehicles without access never snap onto a road', () {
      final footwayOnly = RoadGraph()
        ..addSegments([
          segment(9, const [LatLng(0, 0), LatLng(0, 0.001)],
              tags: const {'highway': 'footway'}),
        ]);
      expect(
        footwayOnly.project(const LatLng(0.0001, 0), VehicleType.car),
        isNull,
      );
      expect(
        footwayOnly.project(const LatLng(0.0001, 0), VehicleType.walking),
        isNotNull,
      );
    });

    test('A* plans across the junction and fails when disconnected', () {
      final graph = buildGraph();
      final plan = graph.plan(
        start: const LatLng(0, 0),
        goal: const LatLng(0.001, 0.001),
        vehicle: VehicleType.car,
      );
      expect(plan, isNotNull);
      expect(plan!.edges, isNotEmpty);
      expect(plan.startT, inInclusiveRange(0, 1));
      expect(plan.endT, inInclusiveRange(0, 1));

      // The isolated way shares no nodes with the junction.
      final disconnected = graph.plan(
        start: const LatLng(0, 0),
        goal: const LatLng(10.0005, 10),
        vehicle: VehicleType.car,
      );
      expect(disconnected, isNull);
    });

    test('oneway against travel is refused for cars', () {
      // One-way westbound: direction applies along node order (index 0 -> 1),
      // so eastbound travel (t increases) is forbidden for cars.
      final westbound = RoadGraph()
        ..addSegments([
          segment(4, const [LatLng(0, 0.001), LatLng(0, 0)],
              tags: const {'highway': 'residential', 'oneway': 'yes'}),
        ]);

      final withTraffic = westbound.plan(
        start: const LatLng(0, 0.0008),
        goal: const LatLng(0, 0.0002),
        vehicle: VehicleType.car,
      );
      expect(withTraffic, isNotNull);

      final againstTraffic = westbound.plan(
        start: const LatLng(0, 0.0002),
        goal: const LatLng(0, 0.0008),
        vehicle: VehicleType.car,
      );
      expect(againstTraffic, isNull);

      // Walkers ignore oneways.
      final walking = westbound.plan(
        start: const LatLng(0, 0.0002),
        goal: const LatLng(0, 0.0008),
        vehicle: VehicleType.walking,
      );
      expect(walking, isNotNull);
    });
  });

  group('movement engine (spec §6)', () {
    /// Attaches to a small residential road under the fix coordinates so the
    /// engine exercises the real acceleration/movement path.
    MovementController makeEngine({
      required VehicleType vehicleType,
      required double targetKmh,
      double latitude = 24.8607,
      double longitude = 67.0010,
    }) {
      final network = RoadNetwork();
      network.graph.addSegments([
        segment(100, [
          LatLng(latitude, longitude),
          LatLng(latitude + 0.002, longitude),
        ]),
      ]);
      var fix = SimulatedLocation(
        latitude: latitude,
        longitude: longitude,
        speedMps: 0,
        bearing: 0,
        vehicleType: vehicleType,
      );
      return MovementController(
        network: network,
        currentFix: () => fix,
        emitFix: (next) => fix = next,
        engineActive: () => true,
        vehicle: () => vehicleType,
        targetSpeedKmh: () => targetKmh,
        onArrived: (_) {},
      );
    }

    test('speed ramps up from standstill, bounded by the target', () {
      final engine =
          makeEngine(vehicleType: VehicleType.car, targetKmh: 36);
      engine.press(Control.forward);

      // First tick: still (almost) at standstill — no teleport, no instant
      // speed jump.
      engine.debugTick(0.001);
      expect(engine.speedMps, lessThan(1.0));

      // Realistic car ramp: 2.5 m/s² => after 1.2 s about 3 m/s, nowhere
      // near the 10 m/s target (36 km/h).
      for (var i = 0; i < 12; i++) {
        engine.debugTick(0.1);
      }
      expect(engine.speedMps, closeTo(3.0, 0.1));
      expect(engine.speedMps, lessThan(10));

      // ~4 more seconds brings it to the target and it never exceeds it.
      for (var i = 0; i < 45; i++) {
        engine.debugTick(0.1);
      }
      expect(engine.speedMps, closeTo(10, 0.01));
      engine.release(Control.forward);
    });

    test('release decelerates to a full stop', () {
      final engine =
          makeEngine(vehicleType: VehicleType.car, targetKmh: 36);
      engine.press(Control.forward);
      for (var i = 0; i < 45; i++) {
        engine.debugTick(0.1);
      }
      expect(engine.speedMps, closeTo(10, 0.01));

      // Comfortable braking at 3.5 m/s² stops from 10 m/s in ~3 s.
      engine.release(Control.forward);
      for (var i = 0; i < 40; i++) {
        engine.debugTick(0.1);
      }
      expect(engine.speedMps, 0);
      expect(engine.isMoving, isFalse);
    });

    test('(0,0) no-fix never invents a position or an error box', () {
      // A (0, 0) fix is the "no GPS fix" sentinel: rejected by the road
      // attach, no position fabricated — and (user request) NO status box.
      final engine = makeEngine(
        vehicleType: VehicleType.car,
        targetKmh: 50,
        latitude: 0,
        longitude: 0,
      );
      engine.press(Control.forward);
      for (var i = 0; i < 20; i++) {
        engine.debugTick(0.1);
      }
      expect(engine.position, isNull);
      expect(engine.hasRoadEdge, isFalse);
      expect(engine.speedMps, 0);
      expect(engine.statusMessage.value, isNull);
      engine.release(Control.forward);
      engine.reset();
      expect(engine.statusMessage.value, isNull);
    });

    test('off-road the vehicle drives freely without a route (user request)',
        () {
      // No roads at all: driving must still move the vehicle by
      // dead-reckoning on its heading — and no "Off road" box may appear.
      final network = RoadNetwork();
      var fix = SimulatedLocation(
        latitude: 10,
        longitude: 20,
        speedMps: 0,
        bearing: 90,
        vehicleType: VehicleType.car,
      );
      final engine = MovementController(
        network: network,
        currentFix: () => fix,
        emitFix: (next) => fix = next,
        engineActive: () => true,
        vehicle: () => VehicleType.car,
        targetSpeedKmh: () => 36,
        onArrived: (_) {},
      );
      engine.syncTo(fix);
      engine.debugTick(0.1);
      expect(engine.position, isNotNull);
      expect(engine.hasRoadEdge, isFalse);
      expect(engine.statusMessage.value, isNull);

      engine.press(Control.forward);
      final start = engine.position!;
      for (var i = 0; i < 50; i++) {
        engine.debugTick(0.1);
      }
      expect(engine.isMoving, isTrue);
      expect(engine.hasRoadEdge, isFalse);
      expect(engine.statusMessage.value, isNull);
      final moved = haversineMeters(start, engine.position!);
      expect(moved, greaterThan(1));
      // Heading 90 = east: the emitted fix follows the free movement.
      expect(fix.longitude, greaterThan(start.longitude));

      engine.release(Control.forward);
      engine.reset();
      expect(engine.speedMps, 0);
    });

    test('destination tracking + manual override cancels autopilot', () {
      final engine =
          makeEngine(vehicleType: VehicleType.car, targetKmh: 50);
      engine.setDestination(const LatLng(0.001, 0.001));
      expect(engine.destination, isNotNull);
      engine.clearDestination();
      expect(engine.destination, isNull);
      engine.reset();
    });
  });

  group('direction availability (spec §6)', () {
    /// Builds an engine anchored to [segments] around the given fix so the
    /// first tick projects onto the road and recomputes the enabled set.
    MovementController engineOn(
      List<RoadSegment> segments, {
      required double latitude,
      required double longitude,
    }) {
      final network = RoadNetwork();
      network.graph.addSegments(segments);
      var fix = SimulatedLocation(
        latitude: latitude,
        longitude: longitude,
        speedMps: 0,
        bearing: 0,
        vehicleType: VehicleType.car,
      );
      return MovementController(
        network: network,
        currentFix: () => fix,
        emitFix: (next) => fix = next,
        engineActive: () => true,
        vehicle: () => VehicleType.car,
        targetSpeedKmh: () => 30,
        onArrived: (_) {},
      );
    }

    Set<Control> availableAfterFirstTick(MovementController engine) {
      engine.debugTick(0.01);
      return engine.availableControls.value;
    }

    test('everything stays enabled while no road is anchored', () {
      final engine = engineOn(const [], latitude: 0, longitude: 0);
      final controls = availableAfterFirstTick(engine);
      expect(controls, containsAll(Control.values));
      expect(engine.hasRoadEdge, isFalse);
    });

    test('a straight road with no junction disables the turn buttons', () {
      final engine = engineOn([
        segment(1, const [LatLng(0, 0), LatLng(0, 0.002)]),
      ], latitude: 0, longitude: 0.0005);
      final controls = availableAfterFirstTick(engine);
      expect(controls, contains(Control.forward));
      expect(controls, contains(Control.backward));
      expect(controls, isNot(contains(Control.left)));
      expect(controls, isNot(contains(Control.right)));

      // Pressing a disabled direction is a no-op (never cancels autopilot
      // or starts a session behind a button the UI refused to show).
      engine.press(Control.left);
      expect(engine.leftPressed, isFalse);
    });

    test('a junction enables the branches on every side', () {
      final engine = engineOn([
        segment(1, const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)]),
        segment(2, const [
          LatLng(-0.001, 0.001),
          LatLng(0, 0.001),
          LatLng(0.001, 0.001),
        ]),
      ], latitude: 0, longitude: 0.0008);
      final controls = availableAfterFirstTick(engine);
      expect(controls, containsAll(Control.values));
    });

    test('a one-way street disables reversing for cars', () {
      final engine = engineOn([
        segment(1, const [LatLng(0, 0.001), LatLng(0, 0)],
            tags: const {'highway': 'residential', 'oneway': 'yes'}),
      ], latitude: 0, longitude: 0.0005);
      final controls = availableAfterFirstTick(engine);
      expect(controls, contains(Control.forward));
      expect(controls, isNot(contains(Control.backward)));
      expect(controls, isNot(contains(Control.left)));
      expect(controls, isNot(contains(Control.right)));
    });
  });

  group('route preview polyline (spec §10)', () {
    RoadGraph buildJunction() {
      final graph = RoadGraph();
      graph.addSegments([
        segment(1, const [LatLng(0, 0), LatLng(0, 0.001), LatLng(0, 0.002)]),
        segment(2, const [
          LatLng(-0.001, 0.001),
          LatLng(0, 0.001),
          LatLng(0.001, 0.001),
        ]),
      ]);
      return graph;
    }

    test('single-edge plan yields the partial start and end points', () {
      final plan = buildJunction().plan(
        start: const LatLng(0, 0.0002),
        goal: const LatLng(0, 0.0008),
        vehicle: VehicleType.car,
      );
      expect(plan, isNotNull);
      final line = planPolyline(plan!);
      expect(line, hasLength(2));
      // The fixture road runs east-west (along the longitude).
      expect(line.first.longitude, closeTo(0.0002, 1e-6));
      expect(line.last.longitude, closeTo(0.0008, 1e-6));
      expect(line.first.latitude, closeTo(0, 1e-9));
    });

    test('multi-edge plan includes the junction vertex', () {
      final plan = buildJunction().plan(
        start: const LatLng(0, 0.0002),
        goal: const LatLng(0.0005, 0.001),
        vehicle: VehicleType.car,
      );
      expect(plan, isNotNull);
      expect(plan!.edges, hasLength(2));
      final line = planPolyline(plan);
      expect(line, hasLength(3));
      expect(line[1].latitude, closeTo(0, 1e-9));
      expect(line[1].longitude, closeTo(0.001, 1e-9));
      expect(line[2].latitude, closeTo(0.0005, 1e-6));
      expect(line[2].longitude, closeTo(0.001, 1e-9));
    });
  });

  group('camera stamp composer (Cam tab)', () {
    const data = StampData(
      latitude: '1.500000',
      longitude: '2.500000',
      date: '27 Sep 2026',
      time: '12:00',
      address: 'Karachi, Pakistan',
      gpsValid: true,
    );

    Future<Uint8List> makeFrame(int width, int height) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder, Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()))
          .drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..color = const Color(0xFFFF00FF), // magenta marker
      );
      final image = await recorder.endRecording().toImage(width, height);
      return (await image.toByteData(format: ui.ImageByteFormat.png))!
          .buffer
          .asUint8List();
    }

    Future<({Uint8List rgba, int width, int height})> decodeRgba(
      Uint8List bytes,
    ) async {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final bd =
          await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return (
        rgba: bd!.buffer.asUint8List(),
        width: frame.image.width,
        height: frame.image.height,
      );
    }

    Color pixelAt(Uint8List rgba, int width, int x, int y) {
      final i = (y * width + x) * 4;
      return Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]);
    }

    test('output keeps the frame size and aspect (no crop, no resize)',
        () async {
      final frame = await makeFrame(120, 160);
      final photo = await composeStamp(frame: frame, data: data);
      expect(photo, isNotNull);
      expect(photo!.width, 120);
      expect(photo.height, 160);

      final out = await decodeRgba(photo.bytes);
      expect(out.width, 120);
      expect(out.height, 160);

      // The untouched top of the frame still carries the original pixels —
      // the old implementation cover-fit into 720x1080 and cropped them away.
      expect(pixelAt(out.rgba, out.width, 60, 8), const Color(0xFFFF00FF));

      // The stamp card is burned into the bottom-left of the photo itself.
      expect(pixelAt(out.rgba, out.width, 20, 140), isNot(const Color(0xFFFF00FF)));
    });

    test('disabled stamp leaves every pixel untouched', () async {
      final frame = await makeFrame(80, 120);
      final photo = await composeStamp(
        frame: frame,
        data: data,
        options: const StampOptions(enabled: false),
      );
      expect(photo, isNotNull);
      final out = await decodeRgba(photo!.bytes);
      expect(out.width, 80);
      expect(out.height, 120);
      // Sample grid across the image: still pure magenta everywhere.
      for (final point in [
        (5, 5),
        (40, 10),
        (75, 60),
        (10, 115),
        (40, 110),
        (70, 118),
      ]) {
        expect(
          pixelAt(out.rgba, out.width, point.$1, point.$2),
          const Color(0xFFFF00FF),
          reason: 'pixel at $point should be untouched',
        );
      }
    });

    test('attaches the map thumbnail when provided', () async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder, const Rect.fromLTWH(0, 0, 64, 48)).drawRect(
        const Rect.fromLTWH(0, 0, 64, 48),
        Paint()..color = const Color(0xFF0000FF), // blue marker
      );
      final mapImage = await recorder.endRecording().toImage(64, 48);
      final mapPng =
          (await mapImage.toByteData(format: ui.ImageByteFormat.png))!
              .buffer
              .asUint8List();

      final frame = await makeFrame(120, 160);
      final photo = await composeStamp(
        frame: frame,
        mapImage: mapPng,
        data: data,
      );
      expect(photo, isNotNull);
      expect(photo!.width, 120);
      expect(photo.height, 160);

      // At least a thumbnail's worth of pure blue exists inside the photo —
      // the map was drawn into the card, not merely requested.
      final out = await decodeRgba(photo.bytes);
      var bluePixels = 0;
      for (var i = 0; i < out.rgba.length; i += 4) {
        if (out.rgba[i] == 0 &&
            out.rgba[i + 1] == 0 &&
            out.rgba[i + 2] == 255) {
          bluePixels++;
        }
      }
      expect(bluePixels, greaterThan(100));
    });

    test('a broken frame returns null instead of fabricating a photo',
        () async {
      final photo = await composeStamp(
        frame: Uint8List.fromList([1, 2, 3, 4, 5]),
        data: data,
      );
      expect(photo, isNull);
    });
  });

  group('location state management (persistence, user request)', () {
    test('loadSettings restores the last saved location', () async {
      SharedPreferences.setMockInitialValues({
        'lastLatitude': 18.5273,
        'lastLongitude': 73.8567,
      });
      final sim = SimulationController();
      addTearDown(sim.dispose);
      await sim.loadSettings();
      expect(sim.current.latitude, 18.5273);
      expect(sim.current.longitude, 73.8567);
      expect(sim.settingsLoaded, isTrue);
    });

    test('loadSettings keeps defaults when nothing was saved yet', () async {
      SharedPreferences.setMockInitialValues({});
      final sim = SimulationController();
      addTearDown(sim.dispose);
      await sim.loadSettings();
      expect(sim.current.latitude, 0);
      expect(sim.current.longitude, 0);
      expect(sim.settingsLoaded, isTrue);
    });

    test('every driven position is written so a force-kill reopens on it',
        () async {
      SharedPreferences.setMockInitialValues({});
      final sim = SimulationController();
      addTearDown(sim.dispose);
      await sim.loadSettings();

      sim.applyMovementFix(SimulatedLocation(
        latitude: 12.3456,
        longitude: 78.9101,
        speedMps: 8,
        bearing: 45,
        vehicleType: VehicleType.car,
      ));

      await pumpEventQueue();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('lastLatitude'), 12.3456);
      expect(prefs.getDouble('lastLongitude'), 78.9101);
    });

    test('explicit saveLastLocation writes both coordinates', () async {
      SharedPreferences.setMockInitialValues({});
      final sim = SimulationController();
      addTearDown(sim.dispose);
      sim.saveLastLocation(31.5, 74.25);
      await pumpEventQueue();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('lastLatitude'), 31.5);
      expect(prefs.getDouble('lastLongitude'), 74.25);
    });
  });

  group('search bar coordinate input (user request)', () {
    test('parses comma and space pairs, decimals and negatives', () {
      // Tolerances: LatLng wraps longitude with a modulo, which introduces
      // a one-ulp float error.
      final karachi = MapSearchService.parseCoordinates('24.8607, 67.0011');
      expect(karachi, isNotNull);
      expect(karachi!.latitude, closeTo(24.8607, 1e-9));
      expect(karachi.longitude, closeTo(67.0011, 1e-9));

      final sydney = MapSearchService.parseCoordinates('-33.8688 151.2093');
      expect(sydney, isNotNull);
      expect(sydney!.latitude, closeTo(-33.8688, 1e-9));
      expect(sydney.longitude, closeTo(151.2093, 1e-9));

      final semicolon = MapSearchService.parseCoordinates('18.5273;73.8567');
      expect(semicolon, isNotNull);
      expect(semicolon!.latitude, closeTo(18.5273, 1e-9));
      expect(semicolon.longitude, closeTo(73.8567, 1e-9));
    });

    test('rejects out-of-range pairs and place names', () {
      expect(MapSearchService.parseCoordinates('91, 67'), isNull);
      expect(MapSearchService.parseCoordinates('10, 181'), isNull);
      expect(MapSearchService.parseCoordinates('Karachi, Pakistan'), isNull);
      expect(MapSearchService.parseCoordinates(''), isNull);
      expect(MapSearchService.parseCoordinates('24.8607'), isNull);
    });
  });
}
