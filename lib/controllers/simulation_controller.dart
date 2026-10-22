import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/simulation_constants.dart';
import '../models/app_toast.dart';
import '../models/simulation_state.dart';
import '../models/simulated_location.dart';
import '../models/vehicle_config.dart';
import '../models/vehicle_type.dart';
import '../services/location_service.dart';
import '../services/map_service.dart';
import '../services/permission_service.dart';
import '../services/road_matching_service.dart';
import '../services/simulation_service.dart';
import 'movement_controller.dart';

/// Outcome of a start/update/stop request, mapped onto Tab 1's existing
/// message strings so the original UI stays untouched (spec §14).
class OperationResult {
  const OperationResult({
    required this.success,
    this.errorCode,
    this.message,
    this.startedSession = false,
    this.mockAppSelected,
  });

  final bool success;
  final String? errorCode;
  final String? message;
  final bool startedSession;
  final bool? mockAppSelected;
}

/// Single source of truth for the shared simulation (spec §8).
///
/// Both tabs talk to this controller:
///  - Tab 1 keeps its original manual flow via [setManualLocation]/[stop];
///  - Tab 2 drives the movement engine, interval, style and camera settings.
///
/// High-frequency position updates go through [fix] (a ValueNotifier) so the
/// map can rebuild per frame without re-running the low-frequency status
/// listeners on the ChangeNotifier itself.
class SimulationController extends ChangeNotifier {
  SimulationController() {
    _publish.start(fixProvider: () => _current);
    roadNetwork = RoadNetwork();
    movement = MovementController(
      network: roadNetwork,
      currentFix: () => _current,
      emitFix: applyMovementFix,
      engineActive: () => engineShouldRun,
      vehicle: () => _vehicleType,
      targetSpeedKmh: () => _speedKmh,
      onArrived: _handleArrival,
    );
  }

  final SimulationService _publish = SimulationService();

  /// Local OSM graph + Overpass cell cache shared by both tabs.
  late final RoadNetwork roadNetwork;

  /// The road-constrained movement engine behind Tab 2's controls.
  late final MovementController movement;

  /// Transient "Destination reached" banner source (spec: arrival
  /// notification + in-app feedback).
  final ValueNotifier<String?> arrivalMessage = ValueNotifier<String?>(null);

  /// Top-of-screen toasts (portrait: stacked vertically, landscape:
  /// side by side). Each entry auto-expires after four seconds.
  final ValueNotifier<List<AppToast>> toasts = ValueNotifier([]);
  int _toastSequence = 0;

  SimulationState _state = SimulationState.idle;
  SimulatedLocation _current = SimulatedLocation(
    latitude: 0,
    longitude: 0,
    speedMps: 0,
    bearing: 0,
    vehicleType: VehicleType.car,
  );

  /// Device's real (non-mock) fix, used to center the map before a simulation
  /// exists (spec §3).
  SimulatedLocation? _realDeviceLocation;

  VehicleType _vehicleType = VehicleType.car;
  double _speedKmh = SimulationConstants.defaultSpeedKmh[VehicleType.car]!;
  int _intervalMs = SimulationConstants.defaultPublishIntervalMs;
  bool _cameraFollow = true;
  bool _notificationsEnabled = true;
  bool _showToasts = true;
  bool _stampEnabled = true;
  bool _stampShowMap = true;
  bool _stampShowCoords = true;
  bool _stampShowAddress = true;
  bool _stampShowDateTime = true;
  MapStyle _mapStyle = MapService.defaultStyle;
  bool _mockActive = false;
  bool _settingsLoaded = false;
  bool _resetOnDeveloperOff = false;
  bool _checkingDeveloperReset = false;
  bool _developerResetPending = false;
  bool get developerResetPending => _developerResetPending;
  bool get resetOnDeveloperOff => _resetOnDeveloperOff;

  // ------------------------------------------------------------------ getters

  SimulationState get state => _state;
  SimulatedLocation get current => _current;
  SimulatedLocation? get realDeviceLocation => _realDeviceLocation;
  VehicleType get vehicleType => _vehicleType;
  double get speedKmh => _speedKmh;
  int get publishIntervalMs => _intervalMs;
  bool get cameraFollow => _cameraFollow;
  bool get notificationsEnabled => _notificationsEnabled;
  bool get showToasts => _showToasts;
  bool get stampEnabled => _stampEnabled;
  bool get stampShowMap => _stampShowMap;
  bool get stampShowCoords => _stampShowCoords;
  bool get stampShowAddress => _stampShowAddress;
  bool get stampShowDateTime => _stampShowDateTime;
  MapStyle get mapStyle => _mapStyle;
  bool get mockActive => _mockActive;
  bool get settingsLoaded => _settingsLoaded;
  SimulationService get publisher => _publish;

  /// High-frequency fix stream for the map marker.
  final ValueNotifier<SimulatedLocation> fix = ValueNotifier(
    SimulatedLocation(latitude: 0, longitude: 0, speedMps: 0, bearing: 0),
  );

  VehicleConfig get _config => VehicleConfig.of(_vehicleType);

  double get minSpeedKmh => _config.minSpeedKmh;
  double get maxSpeedKmh => _config.maxSpeedKmh;

  bool get engineShouldRun => _state == SimulationState.running && _mockActive;

  // ------------------------------------------------------------- persistence

  Future<void> loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _intervalMs = SimulationConstants.clampPublishInterval(
        prefs.getInt('publishIntervalMs') ??
            SimulationConstants.defaultPublishIntervalMs,
      );
      final styleIndex = prefs.getInt('mapStyle') ?? 0;
      if (styleIndex >= 0 && styleIndex < MapStyle.values.length) {
        _mapStyle = MapStyle.values[styleIndex];
      }
      _resetOnDeveloperOff = prefs.getBool('resetOnDeveloperOff') ?? false;
      _cameraFollow = prefs.getBool('cameraFollow') ?? true;
      _notificationsEnabled = prefs.getBool('notificationsEnabled') ?? true;
      _showToasts = prefs.getBool('showToasts') ?? true;
      _stampEnabled = prefs.getBool('stampEnabled') ?? true;
      _stampShowMap = prefs.getBool('stampShowMap') ?? true;
      _stampShowCoords = prefs.getBool('stampShowCoords') ?? true;
      _stampShowAddress = prefs.getBool('stampShowAddress') ?? true;
      _stampShowDateTime = prefs.getBool('stampShowDateTime') ?? true;
      final vehicleName = prefs.getString('vehicleType');
      if (vehicleName != null) {
        for (final type in VehicleType.values) {
          if (type.name == vehicleName) _vehicleType = type;
        }
      }
      _speedKmh = clampSpeed(
        prefs.getDouble('speedKmh') ?? _config.defaultSpeedKmh,
      );
      // Last known user location (saved on every explicit set / recenter):
      // the map reopens at the same spot the user left it (local storage).
      final savedLat = prefs.getDouble('lastLatitude');
      final savedLng = prefs.getDouble('lastLongitude');
      if (savedLat != null &&
          savedLng != null &&
          (savedLat != 0 || savedLng != 0)) {
        _current = _current.copyWith(latitude: savedLat, longitude: savedLng);
        _emitFix();
      }
      _settingsLoaded = true;
      notifyListeners();
    } catch (_) {
      // Preferences unavailable (e.g. widget tests): keep the defaults.
      _settingsLoaded = true;
    }
    // Default position: the device's real location until a simulation
    // starts (spec §3). Best effort — the default camera is the fallback.
    await fetchRealLocation();
    await checkDeveloperReset();
  }

  Future<void> _saveInt(String key, int value) async {
    try {
      await (await SharedPreferences.getInstance()).setInt(key, value);
    } catch (_) {}
  }

  Future<void> _saveBool(String key, bool value) async {
    try {
      await (await SharedPreferences.getInstance()).setBool(key, value);
    } catch (_) {}
  }

  Future<void> _saveDouble(String key, double value) async {
    try {
      await (await SharedPreferences.getInstance()).setDouble(key, value);
    } catch (_) {}
  }

  Future<void> _saveString(String key, String value) async {
    try {
      await (await SharedPreferences.getInstance()).setString(key, value);
    } catch (_) {}
  }

  /// Persists the user's location to local storage (spec: user location data
  /// must survive restarts — the map reopens on the last set position).
  void saveLastLocation(double latitude, double longitude) {
    _lastPersistedAt = DateTime.now();
    _saveDouble('lastLatitude', latitude);
    _saveDouble('lastLongitude', longitude);
  }

  DateTime _lastPersistedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Throttled (5 s) location persistence while the vehicle drives, so a
  /// force-kill mid-session still reopens on the position actually reached
  /// ("every single location" must survive restarts — user request).
  void _maybePersistLocation() {
    final now = DateTime.now();
    if (now.difference(_lastPersistedAt).inMilliseconds < 5000) return;
    saveLastLocation(_current.latitude, _current.longitude);
  }

  // ------------------------------------------------------------- start/stop

  /// Tab 1's primary action: permission + mock-app checks, then start or
  /// update the native session (spec §11 sequence).
  Future<OperationResult> setManualLocation(
    double latitude,
    double longitude,
  ) async {
    if (_state == SimulationState.starting ||
        _state == SimulationState.stopping) {
      return const OperationResult(
        success: false,
        errorCode: 'BUSY',
        message: 'The simulation is busy, try again in a moment.',
      );
    }

    final wasIdle = !_mockActive;
    if (wasIdle) _setState(SimulationState.starting);

    try {
      if (!await PermissionService.requestLocationPermission()) {
        if (wasIdle) _setState(SimulationState.idle);
        return OperationResult(
          success: false,
          errorCode: 'PERMISSION_DENIED',
          message:
              'Location permission is required. Enable it in system settings '
              '(Apps -> Relocation -> Permissions -> Location).',
        );
      }
      await PermissionService.requestNotificationPermission();

      final selected = await LocationService.isMockLocationAppSelected();
      if (!selected) {
        if (wasIdle) _setState(SimulationState.idle);
        return OperationResult(
          success: false,
          errorCode: 'MOCK_APP_NOT_SELECTED',
          message:
              'This app is not selected as the location override app.\n\n'
              'Go to: Developer Options -> pick this app as the '
              'location override app, then press Change Location '
              'again.',
          mockAppSelected: false,
        );
      }

      final running = await LocationService.getMockLocationStatus();
      final fix = SimulatedLocation(
        latitude: latitude,
        longitude: longitude,
        speedMps: 0,
        bearing: 0,
        vehicleType: _vehicleType,
        isActive: true,
      );

      if (running) {
        await LocationService.pushMockLocation(fix);
      } else {
        await LocationService.startMockLocationAt(fix);
      }

      _current = fix;
      _mockActive = true;
      _emitFix();
      saveLastLocation(latitude, longitude);
      _publish.start(fixProvider: () => _current, intervalMs: _intervalMs);
      movement.syncTo(fix);
      // A (re)sync means "look at the new position": re-engage camera follow
      // so the map tracks the vehicle in real time (spec: Tab-1 sync ->
      // map movement).
      setCameraFollow(true);
      _setState(SimulationState.running);
      return OperationResult(
        success: true,
        startedSession: !running,
        mockAppSelected: true,
      );
    } on PlatformException catch (e) {
      if (wasIdle) _setState(SimulationState.idle);
      if (e.code == 'MOCK_APP_NOT_SELECTED') _mockActive = false;
      return OperationResult(
        success: false,
        errorCode: e.code,
        message: e.message,
        mockAppSelected: e.code != 'MOCK_APP_NOT_SELECTED',
      );
    } catch (e) {
      if (wasIdle) _setState(SimulationState.idle);
      return OperationResult(
        success: false,
        errorCode: 'UNEXPECTED',
        message: 'Unexpected error: $e',
      );
    }
  }

  /// Drag-and-drop marker (user request): move the simulated position to a
  /// manually dropped point on the map. While a mock session runs the native
  /// publisher is re-synced in place (same path as the Override tab);
  /// otherwise only the local fix moves — and it is saved as the new default.
  Future<OperationResult> setDroppedLocation(
    double latitude,
    double longitude,
  ) async {
    if (_mockActive) {
      return setManualLocation(latitude, longitude);
    }
    final fix = _current.copyWith(
      latitude: latitude,
      longitude: longitude,
      speedMps: 0,
      bearing: 0,
      isActive: false,
    );
    _current = fix;
    _emitFix();
    saveLastLocation(latitude, longitude);
    movement.syncTo(fix);
    setCameraFollow(true);
    notifyListeners();
    return const OperationResult(
      success: true,
      message: 'Position set here — start the session to inject it',
    );
  }

  /// Starts the native session at the current simulated position if it is
  /// not running yet (Tab 2 controls auto-start, spec §11).
  Future<OperationResult> ensureSession() async {
    if (_mockActive && _state == SimulationState.running) {
      return const OperationResult(success: true);
    }
    if (_state == SimulationState.paused) {
      return resume();
    }

    var origin = _current;
    if (origin.latitude == 0 && origin.longitude == 0) {
      final device = _realDeviceLocation;
      origin =
          device ??
          SimulatedLocation(
            latitude: MapService.defaultTarget.latitude,
            longitude: MapService.defaultTarget.longitude,
            speedMps: 0,
            bearing: 0,
            vehicleType: _vehicleType,
          );
    }
    final result = await setManualLocation(origin.latitude, origin.longitude);
    return result;
  }

  /// Movement pause: the native session stays alive and keeps republishing
  /// the last fix (spec §11), only the engine stops advancing.
  OperationResult pause() {
    if (_state != SimulationState.running) {
      return const OperationResult(
        success: false,
        errorCode: 'INVALID_STATE',
        message: 'Nothing is running.',
      );
    }
    _setState(SimulationState.paused);
    return const OperationResult(success: true);
  }

  OperationResult resume() {
    if (_state != SimulationState.paused) {
      return const OperationResult(
        success: false,
        errorCode: 'INVALID_STATE',
        message: 'The simulation is not paused.',
      );
    }
    _setState(SimulationState.running);
    return const OperationResult(success: true);
  }

  /// Full stop: engine (via state), publish loop, native session (spec §11).
  Future<OperationResult> stop() async {
    if (_state == SimulationState.stopping) {
      return const OperationResult(success: false, errorCode: 'BUSY');
    }
    final wasActive = _mockActive || _state != SimulationState.idle;
    if (wasActive) _setState(SimulationState.stopping);

    _publish.stop();
    movement.reset();
    try {
      await LocationService.stopMockLocation();
      _mockActive = false;
      _current = _current.copyWith(speedMps: 0, isActive: false);
      _emitFix();
      if (_current.latitude != 0 || _current.longitude != 0) {
        saveLastLocation(_current.latitude, _current.longitude);
      }
      _setState(SimulationState.idle);
      return const OperationResult(success: true);
    } on PlatformException catch (e) {
      _setState(_mockActive ? SimulationState.running : SimulationState.idle);
      return OperationResult(
        success: false,
        errorCode: e.code,
        message: e.message ?? 'Unable to stop relocation',
      );
    } catch (e) {
      _setState(_mockActive ? SimulationState.running : SimulationState.idle);
      return OperationResult(
        success: false,
        errorCode: 'UNEXPECTED',
        message: 'Unexpected error: $e',
      );
    }
  }

  // ------------------------------------------------------------ engine fixes

  /// Called by the movement engine (Tab 2) whenever the vehicle advances.
  /// Updates the high-frequency fix stream without spamming status listeners.
  void applyMovementFix(SimulatedLocation next) {
    _current = next.copyWith(isActive: _mockActive);
    _emitFix();
    _maybePersistLocation();
  }

  /// Records the device's real location (Tab 1 poll) as the map fallback
  /// center (spec §3).
  void setRealDeviceLocation(double latitude, double longitude) {
    final existing = _realDeviceLocation;
    var changed = false;
    if (existing == null ||
        existing.latitude != latitude ||
        existing.longitude != longitude) {
      _realDeviceLocation = SimulatedLocation(
        latitude: latitude,
        longitude: longitude,
        speedMps: 0,
        bearing: 0,
      );
      changed = true;
    }
    // Until a mock session runs, the app's default position IS the user's
    // real location (spec: mock fixes only once the session is started,
    // otherwise fall back to the real device fix).
    if (!_mockActive && _current.latitude == 0 && _current.longitude == 0) {
      _current = _current.copyWith(latitude: latitude, longitude: longitude);
      _emitFix();
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Reads a fresh fix from the device (real GPS, or the mock fix while a
  /// session is running) and refreshes the fallback location. Returns null
  /// when nothing could be read (permission denied, no provider, tests).
  Future<SimulatedLocation?> fetchRealLocation() async {
    try {
      final data = await LocationService.getCurrentLocation();
      final lat = (data['latitude'] as num?)?.toDouble();
      final lng = (data['longitude'] as num?)?.toDouble();
      if (lat == null || lng == null) return _realDeviceLocation;
      setRealDeviceLocation(lat, lng);
      return _realDeviceLocation;
    } catch (_) {
      // Missing permission/provider: keep whatever fix we already have.
      return _realDeviceLocation;
    }
  }

  /// Where the map's default / "my location" camera aims: the last set or
  /// simulated position (whatever the Override tab chose or the vehicle
  /// drove to stays the default), falling back to the device's real fix and
  /// finally the built-in default.
  SimulatedLocation get mapCenter {
    final hasCurrent = _current.latitude != 0 || _current.longitude != 0;
    if (hasCurrent) return _current;
    final real = _realDeviceLocation;
    if (real != null) return real;
    return SimulatedLocation(
      latitude: MapService.defaultTarget.latitude,
      longitude: MapService.defaultTarget.longitude,
      speedMps: 0,
      bearing: 0,
      vehicleType: _vehicleType,
    );
  }

  /// Snaps the position back to the device's real location (Settings ->
  /// Reset location). A running mock session is re-synced in place so the
  /// native publisher keeps working; otherwise the local fix is replaced.
  Future<OperationResult> resetLocation() async {
    final real = await fetchRealLocation();
    if (real == null) {
      return const OperationResult(
        success: false,
        errorCode: 'LOCATION_UNAVAILABLE',
        message:
            'Device location unavailable. Grant the location permission '
            'and try again.',
      );
    }
    if (_mockActive) {
      final result = await setManualLocation(real.latitude, real.longitude);
      if (!result.success) return result;
      return const OperationResult(
        success: true,
        message: 'Location reset to your real position.',
      );
    }
    _current = _current.copyWith(
      latitude: real.latitude,
      longitude: real.longitude,
      speedMps: 0,
      bearing: 0,
    );
    _emitFix();
    saveLastLocation(real.latitude, real.longitude);
    setCameraFollow(true);
    notifyListeners();
    return const OperationResult(
      success: true,
      message: 'Location reset to your real position.',
    );
  }

  Future<void> setResetOnDeveloperOff(bool value) async {
    try {
      await LocationService.setDeveloperReset(value);
      _resetOnDeveloperOff = value;
      if (!value) _developerResetPending = false;
      await _saveBool('resetOnDeveloperOff', value);
      notifyListeners();
    } catch (_) {
      showToast(
        'Could not save Developer Options reset preference',
        error: true,
      );
    }
  }

  Future<void> checkDeveloperReset() async {
    if (_checkingDeveloperReset) return;
    _checkingDeveloperReset = true;
    try {
      final status = await LocationService.developerResetStatus();
      if (status.containsKey('enabled')) {
        _resetOnDeveloperOff = status['enabled'] == true;
      }
      _developerResetPending =
          _resetOnDeveloperOff && status['pending'] == true;
      if (!_developerResetPending) return;
      notifyListeners();
      final stopped = await stop();
      if (!stopped.success) return;
      // Reject cached mock fixes. Never invent a "real" coordinate if GPS is unavailable.
      final data = await LocationService.getRealLocation();
      final lat = (data['latitude'] as num?)?.toDouble();
      final lng = (data['longitude'] as num?)?.toDouble();
      if (data['isMock'] == true ||
          lat == null ||
          lng == null ||
          !_resetOnDeveloperOff) {
        return;
      }
      final latest = await LocationService.developerResetStatus();
      if (!_resetOnDeveloperOff ||
          latest['enabled'] != true ||
          latest['pending'] != true) {
        return;
      }
      setRealDeviceLocation(lat, lng);
      _current = _current.copyWith(
        latitude: lat,
        longitude: lng,
        speedMps: 0,
        bearing: 0,
        isActive: false,
      );
      _emitFix();
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setDouble('lastLatitude', lat) ||
          !await prefs.setDouble('lastLongitude', lng)) {
        return;
      }
      _lastPersistedAt = DateTime.now();
      await LocationService.acknowledgeDeveloperReset();
      _developerResetPending = false;
      notifyListeners();
    } catch (_) {
      // Native already stopped injection. Keep the pending reset for a later real fix.
    } finally {
      _checkingDeveloperReset = false;
    }
  }

  // ---------------------------------------------------------------- settings

  void setPublishInterval(int ms) {
    final clamped = SimulationConstants.clampPublishInterval(ms);
    if (clamped == _intervalMs) return;
    _intervalMs = clamped;
    _publish.applyInterval(clamped);
    _saveInt('publishIntervalMs', clamped);
    notifyListeners();
  }

  void setVehicleType(VehicleType type) {
    if (type == _vehicleType) return;
    _vehicleType = type;
    _speedKmh = clampSpeed(_config.defaultSpeedKmh);
    _current = _current.copyWith(
      vehicleType: type,
      speedMps: _state == SimulationState.running ? _speedKmh / 3.6 : 0,
    );
    _emitFix();
    movement.onVehicleChanged();
    _saveString('vehicleType', type.name);
    _saveDouble('speedKmh', _speedKmh);
    notifyListeners();
  }

  double clampSpeed(double kmh) =>
      kmh.clamp(_config.minSpeedKmh, _config.maxSpeedKmh);

  void setSpeedKmh(double kmh) {
    final clamped = clampSpeed(kmh);
    if (clamped == _speedKmh) return;
    _speedKmh = clamped;
    _saveDouble('speedKmh', clamped);
    notifyListeners();
  }

  void setMapStyle(MapStyle style) {
    if (style == _mapStyle) return;
    _mapStyle = style;
    _saveInt('mapStyle', style.index);
    notifyListeners();
  }

  void setCameraFollow(bool follow) {
    if (follow == _cameraFollow) return;
    _cameraFollow = follow;
    _saveBool('cameraFollow', follow);
    notifyListeners();
  }

  void setNotificationsEnabled(bool value) {
    if (value == _notificationsEnabled) return;
    _notificationsEnabled = value;
    _saveBool('notificationsEnabled', value);
    notifyListeners();
  }

  void setShowToasts(bool value) {
    if (value == _showToasts) return;
    _showToasts = value;
    _saveBool('showToasts', value);
    notifyListeners();
  }

  void setStampEnabled(bool value) {
    if (value == _stampEnabled) return;
    _stampEnabled = value;
    _saveBool('stampEnabled', value);
    notifyListeners();
  }

  void setStampShowMap(bool value) {
    if (value == _stampShowMap) return;
    _stampShowMap = value;
    _saveBool('stampShowMap', value);
    notifyListeners();
  }

  void setStampShowCoords(bool value) {
    if (value == _stampShowCoords) return;
    _stampShowCoords = value;
    _saveBool('stampShowCoords', value);
    notifyListeners();
  }

  void setStampShowAddress(bool value) {
    if (value == _stampShowAddress) return;
    _stampShowAddress = value;
    _saveBool('stampShowAddress', value);
    notifyListeners();
  }

  void setStampShowDateTime(bool value) {
    if (value == _stampShowDateTime) return;
    _stampShowDateTime = value;
    _saveBool('stampShowDateTime', value);
    notifyListeners();
  }

  // ----------------------------------------------------------------- helpers

  /// Rebuild listeners after engine-only changes (destination, autopilot)
  /// that the [MovementController] (a plain object) cannot announce itself.
  void refresh() => notifyListeners();

  /// Queues a top-of-screen toast (spec §12). The shell renders the queue;
  /// every toast expires on its own after four seconds.
  void showToast(String message, {bool error = false}) {
    final toast = AppToast(
      id: _toastSequence++,
      message: message,
      error: error,
    );
    toasts.value = [...toasts.value, toast];
    Timer(const Duration(seconds: 4), () {
      toasts.value = toasts.value
          .where((entry) => entry.id != toast.id)
          .toList();
    });
  }

  void _setState(SimulationState next) {
    if (next == _state) return;
    _state = next;
    // The movement engine only ticks while the session is RUNNING (spec §11):
    // PAUSED freezes the vehicle but the native publisher keeps the last fix.
    if (next == SimulationState.running) {
      movement.startTicker();
    } else {
      movement.stopTicker();
    }
    notifyListeners();
  }

  void _handleArrival(LatLng destination) {
    arrivalMessage.value =
        'Destination reached at '
        '${destination.latitude.toStringAsFixed(5)}, '
        '${destination.longitude.toStringAsFixed(5)}';
    if (_notificationsEnabled) {
      unawaited(
        LocationService.showArrivalNotification(
          'Destination reached',
          'The simulated vehicle arrived at '
              '${destination.latitude.toStringAsFixed(5)}, '
              '${destination.longitude.toStringAsFixed(5)}',
        ),
      );
    }
    notifyListeners();
  }

  void _emitFix() {
    fix.value = _current;
  }

  @override
  void dispose() {
    _publish.stop();
    movement.reset();
    arrivalMessage.dispose();
    toasts.dispose();
    fix.dispose();
    super.dispose();
  }
}
