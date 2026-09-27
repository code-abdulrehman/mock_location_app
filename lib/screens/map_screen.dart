import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:provider/provider.dart';

import '../config/simulation_constants.dart';
import '../controllers/simulation_controller.dart';
import '../models/simulated_location.dart';
import '../models/vehicle_type.dart';
import '../services/map_search_service.dart';
import '../services/map_service.dart';
import '../services/road_matching_service.dart';
import '../widgets/autopilot_panel.dart';
import '../widgets/movement_controls.dart';
import '../widgets/vehicle_marker.dart';
import '../widgets/vehicle_selector.dart';

/// Interactive 3D map tab (spec §5, §6, §9, §10, §12).
///
/// - OpenFreeMap styles (free, no API key), 3D via the liberty style.
/// - Pointer-down on the map suspends camera follow; the camera re-engages
///   on Recenter / Start Autopilot.
/// - Long-press drops a destination pin for the autopilot (only while
///   SimulationConstants.autopilotEnabled; hidden for now).
/// - Vehicle + destination markers are drawn by projecting geo coordinates
///   to screen space every 80 ms (no platform markers needed).
/// - Movement controls can be collapsed for a clean map view.
class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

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

  // One-shot "open centered on the location" flag (see _centerOnLocationOnce).
  bool _initialCentered = false;

  // Google-Maps-style place search (top collapsible controls): name queries
  // hit OSM Nominatim, "lat, long" input resolves locally; results show in
  // a dropdown under the field.
  final TextEditingController _searchCtrl = TextEditingController();
  List<MapSearchResult> _searchResults = const [];
  bool _searching = false;
  String? _searchError;

  // Editable location pin (user request): tap the map to drop it, drag it
  // anywhere, and releasing the drag (or "Set here") makes that spot the
  // user's location. Properly managed state — it survives rebuilds until
  // confirmed or cancelled.
  LatLng? _pendingPin;
  math.Point<double>? _pinPoint;

  // Drag-and-drop ghost: `_dragTarget` says which pin is under the finger
  // (`_dragVehicle` = position marker, `_dragPin` = pending location pin).
  static const int _dragVehicle = 0;
  static const int _dragPin = 1;
  int? _dragTarget;
  math.Point<double>? _dragPoint;
  math.Point<double>? _dragBase;

  // Projection scheduling: single-flight with a trailing re-run so a camera
  // move during an in-flight projection is never dropped (marker must stay
  // glued to the map while scrolling / zooming).
  bool _projectQueued = false;
  bool _projectionDirty = false;

  bool _controlsVisible = true;
  bool _topControlsVisible = true;
  bool _pickingDestination = false;

  // Route preview: the planned polyline current-position -> destination,
  // drawn automatically whenever the destination or position changes.
  Line? _routeLine;
  Timer? _routeDebounce;
  VehicleType? _routeVehicle;

  @override
  void initState() {
    super.initState();
    _sim = context.read<SimulationController>();
    _sim.arrivalMessage.addListener(_onArrival);
    _sim.fix.addListener(_onFixChanged);
    _sim.addListener(_onControllerStateChanged);
    _routeVehicle = _sim.vehicleType;
    _lastCamera = _initialCamera();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _sim.removeListener(_onControllerStateChanged);
    _sim.arrivalMessage.removeListener(_onArrival);
    _sim.fix.removeListener(_onFixChanged);
    _projectionTimer?.cancel();
    _routeDebounce?.cancel();
    super.dispose();
  }

  /// Every fix publish (engine tick or a Tab-1 sync) re-projects the marker
  /// immediately instead of waiting for the next 80 ms timer frame, so the
  /// vehicle visibly moves in real time.
  void _onFixChanged() {
    _centerOnLocationOnce();
    _scheduleRoutePreview();
    _scheduleProjection();
  }

  /// SharedPreferences load / permission polls notify the controller too —
  /// retry the one-shot centering whenever that happens.
  void _onControllerStateChanged() {
    if (!_initialCentered) _centerOnLocationOnce();
  }

  /// Batches re-projections to a single in-flight pass: the loop re-runs
  /// while new camera moves / fixes arrive, so the marker and the dropped
  /// pin are never drawn from stale screen coordinates (zoom/pan drift).
  void _scheduleProjection() {
    _projectionDirty = true;
    if (_projectQueued || _controller == null) return;
    _projectQueued = true;
    Future.microtask(() async {
      while (_projectionDirty && mounted && _controller != null) {
        _projectionDirty = false;
        await _project();
      }
      _projectQueued = false;
    });
  }

  void _onArrival() {
    final message = _sim.arrivalMessage.value;
    if (message == null) return;
    if (mounted && _sim.showToasts) _sim.showToast(message);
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

  /// Top controls always sit below the status bar / safe area.
  double _topInset(BuildContext context) => MediaQuery.paddingOf(context).top;

  void _onMapCreated(MapLibreMapController controller) {
    _controller = controller;
    _styleUrl ??= MapService.styleUrl(_sim.mapStyle);
    _projectionTimer?.cancel();
    _projectionTimer =
        Timer.periodic(const Duration(milliseconds: 80), (_) => _project());
    _centerOnLocationOnce();
    unawaited(_project());
  }

  /// The map always OPENS centered on the user's location (user request:
  /// "location default center me map show ho"). The initial camera is built
  /// in initState, before SharedPreferences finishes loading — without this
  /// one-shot the restored location could stay parked at a screen edge or
  /// behind the FWD/BACK controls. Runs once, as soon as the map exists,
  /// settings are loaded and a real fix (saved or device) is known.
  void _centerOnLocationOnce() {
    if (_initialCentered) return;
    if (!_sim.settingsLoaded) return;
    final fix = _sim.current;
    if (fix.latitude == 0 && fix.longitude == 0) return;
    final map = _controller;
    if (map == null) return;
    _initialCentered = true;
    _followed = LatLng(fix.latitude, fix.longitude);
    _followedBearing = fix.bearing;
    unawaited(() async {
      try {
        await map.moveCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(
              target: LatLng(fix.latitude, fix.longitude),
              zoom: 16.5,
              tilt: 50,
              bearing: fix.bearing,
            ),
          ),
        );
      } catch (_) {
        // Map may be disposing.
      }
    }());
  }

  math.Point<double> _toScreenPoint(math.Point raw, double dpr) =>
      math.Point<double>(raw.x.toDouble() / dpr, raw.y.toDouble() / dpr);

  /// Projects the vehicle/destination onto screen space and, while camera
  /// follow is enabled, keeps the camera locked onto the vehicle.
  Future<void> _project() async {
    final map = _controller;
    if (map == null || !mounted) return;

    // Native projection = PHYSICAL pixels, Flutter overlays = LOGICAL —
    // captured before any await (device pixel ratio, e.g. 2 on a 720p/320dpi
    // phone). Without this division every marker renders at dpr × its
    // offset: pinned to the bottom-right corner when the camera centers on
    // it, sliding at double speed while zooming / scrolling (user report).
    final dpr = MediaQuery.devicePixelRatioOf(context);

    final fix = _sim.current;
    final dest = _sim.movement.destination;
    final pin = _pendingPin;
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
    if (pin != null) targets.add(pin);
    if (targets.isEmpty) {
      if (_vehiclePoint != null || _destPoint != null || _pinPoint != null) {
        setState(() {
          _vehiclePoint = null;
          _destPoint = null;
          _pinPoint = null;
        });
      }
      return;
    }

    // Convert with the pixel ratio captured at the top of this frame.
    List<math.Point> points;
    try {
      points = await map.toScreenLocationBatch(targets);
    } catch (_) {
      return;
    }
    if (!mounted || points.length != targets.length) return;

    var index = 0;
    final vehiclePoint =
        hasVehicle ? _toScreenPoint(points[index++], dpr) : null;
    final destPoint =
        dest != null ? _toScreenPoint(points[index++], dpr) : null;
    final pinPoint = pin != null ? _toScreenPoint(points[index], dpr) : null;

    final vehicleChanged =
        vehiclePoint?.x != _vehiclePoint?.x ||
        vehiclePoint?.y != _vehiclePoint?.y;
    final destChanged =
        destPoint?.x != _destPoint?.x || destPoint?.y != _destPoint?.y;
    final pinChanged = pinPoint?.x != _pinPoint?.x || pinPoint?.y != _pinPoint?.y;
    if (!vehicleChanged && !destChanged && !pinChanged) return;

    setState(() {
      _vehiclePoint = vehiclePoint;
      _destPoint = destPoint;
      _pinPoint = pinPoint;
    });
  }

  void _suspendFollow(PointerDownEvent _) {
    // Picking a destination must not throw the camera away mid-choice.
    if (!_pickingDestination && _sim.cameraFollow) {
      _sim.setCameraFollow(false);
    }
  }

  // ------------------------------------------------------ drag-and-drop pin

  /// Shared drag handling for the position marker and the pending pin.
  /// Camera follow is suspended so the projection loop does not yank the
  /// dragged pin out from under the finger.
  void _onDragStart(int target, math.Point<double>? base) {
    if (_sim.cameraFollow) _sim.setCameraFollow(false);
    _dragTarget = target;
    _dragBase = base;
  }

  void _onMarkerDragStart(DragStartDetails _) =>
      _onDragStart(_dragVehicle, _vehiclePoint);

  void _onPinDragStart(DragStartDetails _) =>
      _onDragStart(_dragPin, _pinPoint);

  void _onDragUpdate(DragUpdateDetails details) {
    // details.delta is only the step since the PREVIOUS event — accumulate
    // it onto the current ghost position (using the drag-start base here
    // made the pin twitch in place instead of following the finger, the
    // "ek jagah drop ho jata hai, movable nahi hota" bug).
    final current = _dragPoint ??
        _dragBase ??
        (_dragTarget == _dragPin ? _pinPoint : _vehiclePoint);
    if (current == null) return;
    final next = math.Point<double>(
      current.x + details.delta.dx,
      current.y + details.delta.dy,
    );
    setState(() => _dragPoint = next);
  }

  void _onDragCancel() {
    setState(() {
      _dragPoint = null;
      _dragBase = null;
      _dragTarget = null;
    });
  }

  /// On release the dropped screen point is converted back to geo
  /// coordinates and becomes the user's location (mock session updates in
  /// place; otherwise the local fix moves and is saved as the default).
  Future<void> _onDragEnd() async {
    final target = _dragTarget;
    final point = _dragPoint;
    setState(() {
      _dragPoint = null;
      _dragBase = null;
      _dragTarget = null;
    });
    if (point == null || target == null) return;
    final map = _controller;
    if (map == null) return; // Test placeholder: nothing to convert with.
    if (!mounted) return;
    try {
      // Inverse of the projection: `_dragPoint` is in LOGICAL pixels, the
      // native conversion expects PHYSICAL — scale back up by the dpr.
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final latLng = await map.toLatLng(
        math.Point<double>(point.x * dpr, point.y * dpr),
      );
      if (target == _dragPin) {
        setState(() => _pendingPin = latLng);
      }
      await _applyDroppedLocation(latLng);
    } catch (_) {
      // Map disposing / conversion failed: keep the previous position.
    }
  }

  /// Sets the user's location to [point] (dropped pin or dragged marker),
  /// clears the pending pin and reports the outcome.
  Future<void> _applyDroppedLocation(LatLng point) async {
    final result =
        await _sim.setDroppedLocation(point.latitude, point.longitude);
    if (!mounted) return;
    setState(() {
      _pendingPin = null;
      _pinPoint = null;
      _dragPoint = null;
      _dragBase = null;
      _dragTarget = null;
    });
    _scheduleProjection();
    if (_sim.showToasts) {
      _sim.showToast(
        result.message ??
            (result.success
                ? 'Location set here'
                : 'Could not set the location'),
        error: !result.success,
      );
    }
  }

  Future<void> _confirmPin() async {
    final pin = _pendingPin;
    if (pin == null) return;
    await _applyDroppedLocation(pin);
  }

  void _cancelPin() {
    setState(() {
      _pendingPin = null;
      _pinPoint = null;
      _dragPoint = null;
      _dragBase = null;
      _dragTarget = null;
    });
    _scheduleProjection();
  }

  Future<void> _recenter() async {
    // This button NEVER resets the position — "Reset location" lives in
    // Settings (user request). It simply opens the map at the spot the user
    // has actually moved to, and persists that location to local storage.
    var target = _sim.current;
    var hasTarget = target.latitude != 0 || target.longitude != 0;
    if (!hasTarget) {
      // No fix yet: read the device once so the button still lands
      // somewhere sensible.
      await _sim.fetchRealLocation();
      final real = _sim.realDeviceLocation;
      if (real != null) {
        target = real;
        hasTarget = true;
      }
    }
    if (!hasTarget) target = _sim.mapCenter;
    _sim.saveLastLocation(target.latitude, target.longitude);
    _sim.setCameraFollow(true);
    // Pre-seed the follow target so the 80 ms projection loop does not
    // immediately fight the running animation.
    _followed = LatLng(target.latitude, target.longitude);
    _followedBearing = target.bearing;
    final map = _controller;
    if (map == null) return;
    try {
      await map.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: LatLng(target.latitude, target.longitude),
            zoom: 16.5,
            tilt: 50,
            bearing: target.bearing,
          ),
        ),
      );
    } catch (_) {
      // Map may be disposing.
    }
  }

  // ----------------------------------------------------------------- search

  /// Runs the search bar query: "lat, long" resolves locally, name queries
  /// hit OSM Nominatim and fill the dropdown (Google Maps style, up to 6
  /// results — same-name places each get their own row).
  Future<void> _runSearch() async {
    final query = _searchCtrl.text.trim();
    if (query.isEmpty) {
      setState(() {
        _searchResults = const [];
        _searchError = null;
      });
      return;
    }
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final results = await MapSearchService.search(query);
      if (!mounted) return;
      setState(() {
        _searchResults = results;
        _searching = false;
        _searchError = results.isEmpty ? 'No places found' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _searchResults = const [];
        _searching = false;
        _searchError = 'Search failed — check connection';
      });
    }
  }

  /// Dropdown tap: drops the editable pin at the hit and flies the camera
  /// there — the user fine-tunes by dragging, then confirms with "Set here".
  Future<void> _selectSearchResult(MapSearchResult result) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _searchResults = const [];
      _searchError = null;
      _searchCtrl.text = result.title;
      _pendingPin = result.latLng;
    });
    _scheduleProjection();
    final map = _controller;
    if (map == null) return;
    try {
      await map.moveCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: result.latLng,
            zoom: _lastCamera.zoom < 14 ? 16 : _lastCamera.zoom,
            bearing: _lastCamera.bearing,
            tilt: _lastCamera.tilt,
          ),
        ),
      );
    } catch (_) {
      // Map may be disposing.
    }
  }

  Widget _buildSearchBar() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          elevation: 4,
          child: TextField(
            controller: _searchCtrl,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => unawaited(_runSearch()),
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontSize: 14, color: Colors.black87),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search place or coordinates',
              hintStyle: const TextStyle(fontSize: 13, color: Colors.black45),
              prefixIcon: const Icon(
                Icons.search,
                size: 20,
                color: Colors.black54,
              ),
              suffixIcon: _searchCtrl.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(
                        Icons.close,
                        size: 18,
                        color: Colors.black54,
                      ),
                      tooltip: 'Clear search',
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() {
                          _searchResults = const [];
                          _searchError = null;
                        });
                      },
                    ),
              border: const OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(12)),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
          ),
        ),
        if (_searching || _searchError != null || _searchResults.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Material(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              elevation: 6,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    : _searchError != null
                        ? Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Text(
                              _searchError!,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.black54,
                              ),
                            ),
                          )
                        : ListView(
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            children: [
                              for (final result in _searchResults)
                                ListTile(
                                  dense: true,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 0,
                                  ),
                                  leading: const Icon(
                                    Icons.location_on_outlined,
                                    size: 20,
                                    color: Colors.redAccent,
                                  ),
                                  title: Text(
                                    result.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    result.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: Colors.black54,
                                    ),
                                  ),
                                  onTap: () =>
                                      unawaited(_selectSearchResult(result)),
                                ),
                            ],
                          ),
              ),
            ),
          ),
      ],
    );
  }

  /// Bottom bar for the pending location pin: drag the pin to adjust it,
  /// then confirm ("Set here") or cancel. Placed above the movement
  /// controls so it never covers them.
  Widget _buildPinBar() {    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              const Icon(Icons.push_pin, size: 16, color: Colors.redAccent),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Pin dropped — drag it or set here',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton(
                onPressed: _cancelPin,
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
              const SizedBox(width: 4),
              FilledButton(
                onPressed: _confirmPin,
                child: const Text('Set here', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Explicit destination entry (spec §10): a form for users who prefer
  /// typed coordinates over long-pressing the map. Hidden while autopilot
  /// is disabled (SimulationConstants.autopilotEnabled = false).
  Future<void> _openDestinationForm() async {
    if (!SimulationConstants.autopilotEnabled) return;
    if (!mounted) return;
    final preset = _sim.mapCenter;
    final destination = await showDialog<LatLng>(
      context: context,
      builder: (_) => _DestinationDialog(
        initialLatitude: preset.latitude,
        initialLongitude: preset.longitude,
      ),
    );

    if (destination == null || !mounted) return;
    _confirmDestination(destination);
  }

  void _onMapLongClick(math.Point<double> _, LatLng latLng) {
    // Long-press only drops an autopilot destination; inert while the
    // autopilot options are hidden.
    if (!SimulationConstants.autopilotEnabled) return;
    _confirmDestination(latLng);
  }

  /// Single tap: in pick mode it drops the autopilot destination (spec §10).
  /// While autopilot is hidden it drops the EDITABLE location pin — drag it
  /// to fine-tune, then confirm to set the user's location there.
  void _onMapTapped(math.Point<double> _, LatLng latLng) {
    if (SimulationConstants.autopilotEnabled) {
      if (!_pickingDestination) return;
      _confirmDestination(latLng);
      return;
    }
    // Autopilot hidden: a tap drops the editable location pin (spec addition).
    FocusScope.of(context).unfocus();
    setState(() {
      _pendingPin = latLng;
      _searchResults = const [];
      _searchError = null;
    });
    _scheduleProjection();
  }

  void _confirmDestination(LatLng destination) {
    if (!SimulationConstants.autopilotEnabled) return;
    _sim.movement.setDestination(destination);
    _sim.refresh();
    _scheduleRoutePreview();
    if (_pickingDestination) {
      setState(() => _pickingDestination = false);
    }
    if (_sim.showToasts) {
      _sim.showToast(
        'Destination set — press Start on the panel to begin autopilot',
      );
    }
  }

  // ---------------------------------------------------------- route preview

  /// Debounces re-planning so fix updates while driving do not run an A*
  /// search per tick. Skipped entirely in widget tests (no map controller)
  /// and while the autopilot options are hidden.
  void _scheduleRoutePreview() {
    if (!SimulationConstants.autopilotEnabled) return;
    if (_inFlutterTest) return;
    _routeDebounce?.cancel();
    _routeDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      unawaited(_refreshRoutePreview());
    });
  }

  Future<void> _clearRouteLine() async {
    final line = _routeLine;
    _routeLine = null;
    final map = _controller;
    if (line == null || map == null) return;
    try {
      await map.removeLine(line);
    } catch (_) {
      // Map may be disposing.
    }
  }

  /// Draws the road path from the current position to the destination
  /// (spec: route preview — same graph A* the autopilot drives).
  Future<void> _refreshRoutePreview() async {
    final map = _controller;
    if (map == null) return;
    final movement = _sim.movement;
    final destination = movement.destination;
    if (destination == null) {
      await _clearRouteLine();
      return;
    }
    // While the autopilot drives, keep the line that was planned — only
    // draw once if it is missing (Start pressed straight after picking).
    if (movement.autopilotActive && _routeLine != null) return;
    await _clearRouteLine();

    final center = _sim.mapCenter;
    final origin = movement.position ??
        LatLng(center.latitude, center.longitude);
    const pad = SimulationConstants.roadCellDegrees * 0.5;
    try {
      await _sim.roadNetwork.ensureCellsInBounds(
        south: math.min(origin.latitude, destination.latitude) - pad,
        west: math.min(origin.longitude, destination.longitude) - pad,
        north: math.max(origin.latitude, destination.latitude) + pad,
        east: math.max(origin.longitude, destination.longitude) + pad,
      );
      final plan = _sim.roadNetwork.graph.plan(
        start: origin,
        goal: destination,
        vehicle: _sim.vehicleType,
      );
      if (plan == null) return;
      _routeLine = await map.addLine(LineOptions(
        geometry: planPolyline(plan),
        lineColor: '#7C4DFF',
        lineWidth: 5,
        lineOpacity: 0.85,
        lineJoin: 'round',
      ));
    } catch (_) {
      // Style not ready / map disposing: the panel still shows the route.
    }
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();
    final movement = sim.movement;
    final hasDestination = movement.destination != null;
    final driving = movement.autopilotActive;

    final styleUrl = MapService.styleUrl(sim.mapStyle);
    // While dragging, the dragged pin follows the finger instead of the
    // last projected geo point.
    final markerPoint = (_dragTarget == _dragVehicle && _dragPoint != null)
        ? _dragPoint
        : _vehiclePoint;
    final pinScreen = (_dragTarget == _dragPin && _dragPoint != null)
        ? _dragPoint
        : _pinPoint;
    if (_controller != null && _styleUrl != styleUrl) {
      _styleUrl = styleUrl;
      unawaited(_controller!.setStyle(styleUrl));
      // Style reloads drop annotations: redraw the route preview.
      _scheduleRoutePreview();
    }
    if (_routeVehicle != sim.vehicleType) {
      _routeVehicle = sim.vehicleType;
      _scheduleRoutePreview();
    }
    if (!hasDestination && _routeLine != null) {
      unawaited(_clearRouteLine());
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
                      onTap: () => _onMapTapped(
                        const math.Point(200, 300),
                        MapService.defaultTarget,
                      ),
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
                      onCameraMove: (position) {
                        _lastCamera = position;
                        // Re-project on every camera move so the marker
                        // tracks the map while scrolling / zooming instead
                        // of lagging behind by up to 80 ms (user report).
                        _scheduleProjection();
                      },
                      onCameraIdle: _scheduleProjection,
                      onMapClick: _onMapTapped,
                      onMapLongClick: _onMapLongClick,
                      // Gesture tuning: double-tap zoom jumped levels and
                      // tilt let a stray finger pitch the map mid-drag, so
                      // those stay off — but full 360° rotation is back on
                      // (user request). Pinch-zoom and pan keep their raw
                      // speed, controlled by the OS (the plugin exposes no
                      // rate API).
                      doubleClickZoomEnabled: false,
                      rotateGesturesEnabled: true,
                      tiltGesturesEnabled: false,
                      compassEnabled: false,
                    ),
            ),
          ),

          // Position marker (small icon; centered on its projected point).
          // Draggable: drop it anywhere to set the location there.
          if (markerPoint != null)
            Positioned(
              left: markerPoint.x - VehicleMarker.size / 2,
              top: markerPoint.y - VehicleMarker.size / 2,
              child: GestureDetector(
                onPanStart: _onMarkerDragStart,
                onPanUpdate: _onDragUpdate,
                onPanEnd: (_) => unawaited(_onDragEnd()),
                onPanCancel: _onDragCancel,
                  child: Transform.scale(
                    scale: _dragTarget == _dragVehicle && _dragPoint != null
                        ? 1.15
                        : 1.0,
                    child: VehicleMarker(
                      vehicle: sim.vehicleType,
                      // Heading in SCREEN space: geo bearing minus the map's
                      // own rotation keeps the icon pointing the true way
                      // while the user spins the map (360° rotation on).
                      bearing: sim.current.bearing - _lastCamera.bearing,
                      active: sim.mockActive,
                    ),
                  ),
              ),
            ),

          // Editable location pin dropped by a map tap (tip = coordinate).
          if (_pendingPin != null && pinScreen != null)
            Positioned(
              left: pinScreen.x - 20,
              top: pinScreen.y - 40,
              child: GestureDetector(
                onPanStart: _onPinDragStart,
                onPanUpdate: _onDragUpdate,
                onPanEnd: (_) => unawaited(_onDragEnd()),
                onPanCancel: _onDragCancel,
                child: MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: Tooltip(
                    message: 'Location pin — drag to adjust',
                    child: Icon(
                      Icons.location_on,
                      size: 40,
                      color: Colors.redAccent,
                      shadows: const [
                        Shadow(color: Colors.black54, blurRadius: 6),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Destination pin.
          if (_destPoint != null)
            Positioned(
              left: _destPoint!.x - 20,
              top: _destPoint!.y - 36,
              child: const DestinationPin(),
            ),

          // Collapsible top controls, always below the status bar / safe
          // area (landscape puts the tab bar above the map, so the system
          // inset is already consumed there).
          Positioned(
            top: _topInset(context) + 12,
            left: 12,
            right: 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Header row (user layout): [current location] [collapse],
                // always visible and right-aligned.
                Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    _RoundButton(
                      icon: Icons.my_location,
                      tooltip: 'Recenter map',
                      onTap: _recenter,
                    ),
                    const SizedBox(width: 8),
                    _RoundButton(
                      icon: _topControlsVisible
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      tooltip: _topControlsVisible
                          ? 'Hide map controls'
                          : 'Show map controls',
                      onTap: () => setState(
                        () => _topControlsVisible = !_topControlsVisible,
                      ),
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  alignment: Alignment.topRight,
                  child: _topControlsVisible
                      ? Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Row: [vehicle selector] [search bar fills].
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const VehicleSelector(),
                                  const SizedBox(width: 8),
                                  Expanded(child: _buildSearchBar()),
                                ],
                              ),
                              const SizedBox(height: 8),
                              // Full-width location read-out (lat, long +
                              // speed) — content unchanged, just stretched.
                              const _FixPill(),
                            ],
                          ),
                        )
                      : const SizedBox(width: double.infinity),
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
                // Editable pin bar: shown while a tapped pin is pending.
                if (_pendingPin != null) _buildPinBar(),
                // Autopilot options (destination bars, Start panel) are
                // hidden while autopilotEnabled = false.
                if (SimulationConstants.autopilotEnabled)
                  if (hasDestination) ...[
                    const AutopilotPanel(),
                    const SizedBox(height: 8),
                  ] else if (_pickingDestination)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _PickDestinationBar(
                        onCancel: () =>
                            setState(() => _pickingDestination = false),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _SetDestinationBar(
                        onPickOnMap: () =>
                            setState(() => _pickingDestination = true),
                        onTypeCoordinates: _openDestinationForm,
                      ),
                    ),
                // Manual controls are hidden while the autopilot drives —
                // the panel's Stop button is the way out (any manual press
                // would override the route anyway).
                if (!driving) ...[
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
                        onTap: () => setState(
                            () => _controlsVisible = !_controlsVisible),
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
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Coordinate-entry dialog; owns its controllers so they are disposed only
/// after the route's exit animation has fully completed.
class _DestinationDialog extends StatefulWidget {
  const _DestinationDialog({
    required this.initialLatitude,
    required this.initialLongitude,
  });

  final double initialLatitude;
  final double initialLongitude;

  @override
  State<_DestinationDialog> createState() => _DestinationDialogState();
}

class _DestinationDialogState extends State<_DestinationDialog> {
  late final TextEditingController _lat =
      TextEditingController(text: '${widget.initialLatitude}');
  late final TextEditingController _lng =
      TextEditingController(text: '${widget.initialLongitude}');
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _lat.dispose();
    _lng.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Set destination'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _lat,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Latitude',
                hintText: '-90 to 90',
              ),
              validator: (value) {
                final parsed = double.tryParse((value ?? '').trim());
                if (parsed == null) return 'Enter a number';
                if (parsed < -90 || parsed > 90) return 'Must be -90 to 90';
                return null;
              },
            ),
            TextFormField(
              controller: _lng,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Longitude',
                hintText: '-180 to 180',
              ),
              validator: (value) {
                final parsed = double.tryParse((value ?? '').trim());
                if (parsed == null) return 'Enter a number';
                if (parsed < -180 || parsed > 180) {
                  return 'Must be -180 to 180';
                }
                return null;
              },
            ),
            const SizedBox(height: 8),
            const Text(
              'Tip: long-press anywhere on the map to drop a pin instead.',
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!(_formKey.currentState?.validate() ?? false)) return;
            Navigator.pop(
              context,
              LatLng(
                double.parse(_lat.text.trim()),
                double.parse(_lng.text.trim()),
              ),
            );
          },
          child: const Text('Set'),
        ),
      ],
    );
  }
}

/// Entry point for the destination flow: pick on the map (primary) or type
/// coordinates (secondary). Long-press on the map works everywhere too.
class _SetDestinationBar extends StatelessWidget {
  const _SetDestinationBar({
    required this.onPickOnMap,
    required this.onTypeCoordinates,
  });

  final VoidCallback onPickOnMap;
  final VoidCallback onTypeCoordinates;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black87,
      borderRadius: BorderRadius.circular(10),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(10)),
              onTap: onPickOnMap,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.add_location_alt_outlined,
                      color: Colors.redAccent,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Set destination',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        'tap the map to drop the pin',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(color: Colors.white54, fontSize: 10),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          InkWell(
            borderRadius:
                const BorderRadius.horizontal(right: Radius.circular(10)),
            onTap: onTypeCoordinates,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Tooltip(
                message: 'Enter coordinates',
                child: Icon(Icons.keyboard, color: Colors.white70, size: 18),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Active pick mode: instructs the user and allows cancelling.
class _PickDestinationBar extends StatelessWidget {
  const _PickDestinationBar({required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black87,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.only(left: 12, right: 4, top: 4, bottom: 4),
        child: Row(
          children: [
            const Icon(Icons.touch_app, color: Colors.amber, size: 18),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Tap the map to set the destination',
                maxLines: 2,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ),
            TextButton(
              onPressed: onCancel,
              child: const Text(
                'Cancel',
                style: TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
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

/// Live coordinates + speed pill (top-left): tap to copy `lat, lng` to the
/// clipboard (spec addition: quick coordinate read-out on the map).
class _FixPill extends StatelessWidget {
  const _FixPill();

  @override
  Widget build(BuildContext context) {
    final sim = context.read<SimulationController>();
    return ValueListenableBuilder<SimulatedLocation>(
      valueListenable: sim.fix,
      builder: (context, fix, _) {
        final hasFix = fix.latitude != 0 || fix.longitude != 0;
        // 4 decimals (~11 m) keeps the pill narrow enough for small screens.
        final latLngText = hasFix
            ? '${fix.latitude.toStringAsFixed(4)}, '
                '${fix.longitude.toStringAsFixed(4)}'
            : 'No fix yet';
        final kmh = (fix.speedMps * 3.6).round();
        return Tooltip(
          message: 'Copy coordinates',
          child: Material(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: latLngText));
                if (context.mounted && sim.showToasts) {
                  sim.showToast('Coordinates copied');
                }
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                // Stretches to the full row width (user layout); content
                // stays centered so it reads as one wide status strip.
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      latLngText,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(width: 1, height: 12, color: Colors.white24),
                    const SizedBox(width: 8),
                    Text(
                      '$kmh km/h',
                      style: TextStyle(
                        color: kmh > 0 ? Colors.greenAccent : Colors.white54,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
