import 'dart:async';

import 'package:flutter/services.dart';

import '../config/simulation_constants.dart';
import '../models/simulated_location.dart';
import 'location_service.dart';

/// Owns the periodic publish loop that pushes the latest simulated fix to
/// Android's test provider (spec §10).
///
/// The movement engine runs on its own ticker and updates the fix
/// continuously; this timer only decides how often the native side is told
/// about it. Between ticks the native loop keeps republishing the last fix,
/// so consumers never see a gap (spec §10).
class SimulationService {
  Timer? _timer;
  int _intervalMs = SimulationConstants.defaultPublishIntervalMs;
  SimulatedLocation Function()? _fixProvider;
  bool _active = false;

  String? lastError;

  bool get isActive => _active;
  int get intervalMs => _intervalMs;

  void start({
    required SimulatedLocation Function() fixProvider,
    int? intervalMs,
  }) {
    _fixProvider = fixProvider;
    if (intervalMs != null) {
      _intervalMs = SimulationConstants.clampPublishInterval(intervalMs);
    }
    if (_active) return;
    _active = true;
    _restartTimer();
  }

  /// Live interval change (Settings): takes effect immediately without
  /// restarting the native session (spec §12).
  void applyInterval(int ms) {
    _intervalMs = SimulationConstants.clampPublishInterval(ms);
    if (_active) _restartTimer();
  }

  void stop() {
    _active = false;
    _timer?.cancel();
    _timer = null;
  }

  /// One immediate push; also used by the movement engine right after it has
  /// a fresh fix while the periodic timer is the steady-state heartbeat.
  Future<void> publishNow() async {
    final fix = _fixProvider?.call();
    if (fix == null || !fix.isActive) return;
    try {
      await LocationService.pushMockLocation(fix);
      lastError = null;
    } on PlatformException catch (e) {
      lastError = e.message ?? e.code;
    } on MissingPluginException {
      // Test environment: no native side, keep the loop harmless.
      lastError = 'Mock location channel unavailable';
    }
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(
      Duration(milliseconds: _intervalMs),
      (_) => publishNow(),
    );
  }
}
