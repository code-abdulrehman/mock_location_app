import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';
import '../services/map_service.dart';
import '../widgets/autopilot_panel.dart';
import '../widgets/movement_controls.dart';
import '../widgets/vehicle_marker.dart';
import '../widgets/vehicle_selector.dart';

/// Interactive 3D map tab (spec §5, §6, §9, §10, §12).
///
/// - OpenFreeMap styles (free, no API key), 3D via the liberty style.
/// - Pointer-down on the map suspends camera follow; the camera re-engages
///   on Recenter / Start Autopilot.
/// - Long-press drops a destination pin for the autopilot.
/// - Vehicle + destination markers are drawn by projecting geo coordinates
///   to screen space every 80 ms (no platform markers needed).
/// - Movement controls can be collapsed for a clean map view.
class MapScreen extends StatefulWidget {
  const MapScreen({super.key, this.onOpenSettings});

  /// Jump to the Settings tab (null in widget tests).
  final VoidCallback? onOpenSettings;

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  static bool get _inFlutterTest =>
      Platform.environment.containsKey('FLUTTER_TEST');

  late final SimulationController _sim;
  MapLibreMapController? _controller;
  Timer? _projectionTimer;
  String? _styleUrl;

  CameraPosition _lastCamera = MapService.defaultCamera;
  LatLng? _followed;
  double _followedBearing = 0;

  math.Point<double>? _vehiclePoint;
  math.Point<double>? _destPoint;

  bool _controlsVisible = true;

  @override
  void initState() {
    super.initState();
    _sim = context.read<SimulationController>();
    _sim.arrivalMessage.addListener(_onArrival);
    _lastCamera = _initialCamera();
  }

  @override
  void dispose() {
    _sim.arrivalMessage.removeListener(_onArrival);
    _projectionTimer?.cancel();
    super.dispose();
  }

  void _onArrival() {
    final message = _sim.arrivalMessage.value;
    if (message == null) return;
    if (mounted && _sim.showToasts) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: Colors.green.shade700,
            duration: const Duration(seconds: 4),
          ),
        );
    }
    _sim.arrivalMessage.value = null;
  }

  // ------------------------------------------------------------------- map

  CameraPosition _initialCamera() {
    final fix = _sim.current;
    if (fix.latitude != 0 || fix.longitude != 0) {
      return CameraPosition(
        target: LatLng(fix.latitude, fix.longitude),
        zoom: 17.5,
        tilt: 58,
        bearing: fix.bearing,
      );
    }
    final device = _sim.realDeviceLocation;
    if (device != null) {
      return CameraPosition(
        target: LatLng(device.latitude, device.longitude),
        zoom: 15,
        tilt: 45,
      );
    }
    return MapService.defaultCamera;
  }

  void _onMapCreated(MapLibreMapController controller) {
    _controller = controller;
    _styleUrl ??= MapService.styleUrl(_sim.mapStyle);
    _projectionTimer?.cancel();
    _projectionTimer =
        Timer.periodic(const Duration(milliseconds: 80), (_) => _project());
    unawaited(_project());
  }

  math.Point<double> _toScreenPoint(math.Point raw) =>
      math.Point<double>(raw.x.toDouble(), raw.y.toDouble());

  /// Projects the vehicle/destination onto screen space and, while camera
  /// follow is enabled, keeps the camera locked onto the vehicle.
  Future<void> _project() async {
    final map = _controller;
    if (map == null || !mounted) return;

    final fix = _sim.current;
    final dest = _sim.movement.destination;
    final hasVehicle = fix.latitude != 0 || fix.longitude != 0;

    if (hasVehicle && _sim.cameraFollow) {
      final changed =
          _followed == null ||
          _followed!.latitude != fix.latitude ||
          _followed!.longitude != fix.longitude;
      final turning = fix.speedMps > 0.5 &&
          (_followedBearing - fix.bearing).abs() > 1;
      if (changed || turning) {
        _followed = LatLng(fix.latitude, fix.longitude);
        _followedBearing = fix.bearing;
        try {
          await map.moveCamera(
            CameraUpdate.newCameraPosition(
              CameraPosition(
                target: _followed!,
                zoom: _lastCamera.zoom,
                bearing: fix.speedMps > 0.5 ? fix.bearing : _lastCamera.bearing,
                tilt: _lastCamera.tilt,
              ),
            ),
          );
        } catch (_) {
          // Map may be disposing.
        }
      }
    } else if (!hasVehicle) {
      _followed = null;
    }

    final targets = <LatLng>[];
    if (hasVehicle) targets.add(LatLng(fix.latitude, fix.longitude));
    if (dest != null) targets.add(dest);
    if (targets.isEmpty) {
      if (_vehiclePoint != null || _destPoint != null) {
        setState(() {
          _vehiclePoint = null;
          _destPoint = null;
        });
      }
      return;
    }

    List<math.Point> points;
    try {
      points = await map.toScreenLocationBatch(targets);
    } catch (_) {
      return;
    }
    if (!mounted || points.length != targets.length) return;

    var index = 0;
    final vehiclePoint =
        hasVehicle ? _toScreenPoint(points[index++]) : null;
    final destPoint = dest != null ? _toScreenPoint(points[index]) : null;

    final vehicleChanged =
        vehiclePoint?.x != _vehiclePoint?.x ||
        vehiclePoint?.y != _vehiclePoint?.y;
    final destChanged =
        destPoint?.x != _destPoint?.x || destPoint?.y != _destPoint?.y;
    if (!vehicleChanged && !destChanged) return;

    setState(() {
      _vehiclePoint = vehiclePoint;
      _destPoint = destPoint;
    });
  }

  void _suspendFollow(PointerDownEvent _) {
    if (_sim.cameraFollow) _sim.setCameraFollow(false);
  }

  Future<void> _recenter() async {
    _sim.setCameraFollow(true);
    final camera = _initialCamera();
    final map = _controller;
    if (map == null) return;
    try {
      await map.animateCamera(CameraUpdate.newCameraPosition(camera));
    } catch (_) {}
  }

  void _onMapLongClick(math.Point<double> _, LatLng latLng) {
    _sim.movement.setDestination(latLng);
    _sim.refresh();
    if (_sim.showToasts) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Destination set — press Start on the panel to begin autopilot',
            ),
          ),
        );
    }
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();
    final movement = sim.movement;
    final hasDestination = movement.destination != null;

    final styleUrl = MapService.styleUrl(sim.mapStyle);
    if (_controller != null && _styleUrl != styleUrl) {
      _styleUrl = styleUrl;
      unawaited(_controller!.setStyle(styleUrl));
    }

    return Scaffold(
      body: Stack(
        children: [
          // Map layer (or test placeholder — the platform view never boots
          // under flutter_test and would crash maplibre's dispose()).
          Positioned.fill(
            child: Listener(
              onPointerDown: _suspendFollow,
              child: _inFlutterTest
                  ? GestureDetector(
                      onLongPress: () => _onMapLongClick(
                        const math.Point(200, 300),
                        MapService.defaultTarget,
                      ),
                      child: Container(
                        color: Colors.grey.shade300,
                        alignment: Alignment.center,
                        child: const Text('Map (test placeholder)'),
                      ),
                    )
                  : MapLibreMap(
                      styleString: styleUrl,
                      initialCameraPosition: _lastCamera,
                      trackCameraPosition: true,
                      onMapCreated: _onMapCreated,
                      onCameraMove: (position) => _lastCamera = position,
                      onMapLongClick: _onMapLongClick,
                    ),
            ),
          ),

          // Vehicle marker.
          if (_vehiclePoint != null)
            Positioned(
              left: _vehiclePoint!.x - 22,
              top: _vehiclePoint!.y - 22,
              child: VehicleMarker(
                vehicle: sim.vehicleType,
                bearing: sim.current.bearing,
                active: sim.mockActive,
              ),
            ),

          // Destination pin.
          if (_destPoint != null)
            Positioned(
              left: _destPoint!.x - 20,
              top: _destPoint!.y - 36,
              child: const DestinationPin(),
            ),

          // Vehicle selector (top-left).
          const Positioned(
            top: 12,
            left: 12,
            child: VehicleSelector(),
          ),

          // Settings + recenter (top-right stack).
          Positioned(
            top: 12,
            right: 12,
            child: Column(
              children: [
                _RoundButton(
                  icon: Icons.settings,
                  tooltip: 'Settings',
                  onTap: () {
                    widget.onOpenSettings?.call();
                  },
                ),
                const SizedBox(height: 8),
                _RoundButton(
                  icon: Icons.my_location,
                  tooltip: 'Recenter map',
                  onTap: _recenter,
                ),
              ],
            ),
          ),

          // Bottom stack: status banner, autopilot panel, controls.
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ValueListenableBuilder<String?>(
                  valueListenable: movement.statusMessage,
                  builder: (context, status, _) {
                    if (status == null || status.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          child: Row(
                            children: [
                              const Icon(Icons.info_outline,
                                  size: 14, color: Colors.amber),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  status,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                if (hasDestination) ...[
                  const AutopilotPanel(),
                  const SizedBox(height: 8),
                ],
                // Collapse toggle (always visible).
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _RoundButton(
                      icon: _controlsVisible
                          ? Icons.expand_more
                          : Icons.expand_less,
                      tooltip: _controlsVisible
                          ? 'Hide movement controls'
                          : 'Show movement controls',
                      onTap: () =>
                          setState(() => _controlsVisible = !_controlsVisible),
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: _controlsVisible
                      ? const Padding(
                          padding: EdgeInsets.only(top: 8),
                          child: MovementControls(),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Tooltip(
          message: tooltip ?? '',
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
        ),
      ),
    );
  }
}
