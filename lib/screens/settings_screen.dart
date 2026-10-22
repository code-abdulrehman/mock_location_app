import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../config/simulation_constants.dart';
import 'setup_screen.dart';
import '../controllers/simulation_controller.dart';
import '../models/simulation_state.dart';
import '../services/location_service.dart';
import '../services/map_service.dart';
import '../services/permission_service.dart';

/// Settings tab: everything configurable lives here (spec §12).
///
/// Includes the simulation controls (interval, speed), map options, native
/// permission management, notification trigger + toggle and UI toast
/// controls — the same card layout as the Override tab for a consistent UI.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.visible});

  /// IndexedStack keeps every tab alive; refresh permission/mock rows each
  /// time this tab becomes visible so grants made in other tabs (Cam,
  /// Override) show up immediately (persistence request).
  final bool visible;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  String _locationPermission = 'CHECKING...';
  String _notificationPermission = 'CHECKING...';
  String _cameraPermission = 'CHECKING...';
  bool _mockAppSelected = false;
  bool _mockActive = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // First refresh runs in didChangeDependencies (fires right after init).
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.visible) _refresh();
  }

  @override
  void didUpdateWidget(covariant SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Returning from system settings (grant flows) re-reads the real state.
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    await context.read<SimulationController>().checkDeveloperReset();
    final location = await PermissionService.describeLocationPermission();
    final notification = await PermissionService.hasNotificationPermission();
    bool camera = false;
    try {
      camera = await PermissionService.hasCameraPermission();
    } catch (_) {}
    bool selected = false;
    bool active = false;
    try {
      selected = await LocationService.isMockLocationAppSelected();
    } catch (_) {}
    try {
      active = await LocationService.getMockLocationStatus();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _locationPermission = location;
      _notificationPermission = notification ? 'GRANTED' : 'DENIED';
      _cameraPermission = camera ? 'GRANTED' : 'DENIED';
      _mockAppSelected = selected;
      _mockActive = active;
    });
  }

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    context.read<SimulationController>().showToast(message, error: error);
  }

  // ----------------------------------------------------------------- actions

  Future<void> _requestLocationPermission() async {
    final granted = await PermissionService.requestLocationPermission();
    await _refresh();
    if (!mounted) return;
    _toast(
      granted ? 'Location permission granted' : 'Location permission denied',
      error: !granted,
    );
  }

  Future<void> _requestNotificationPermission() async {
    await PermissionService.requestNotificationPermission();
    await _refresh();
    if (!mounted) return;
    _toast('Notification permission updated');
  }

  /// Cam tab permission management also lives in Settings (user request).
  Future<void> _requestCameraPermission() async {
    final granted = await PermissionService.requestCameraPermission();
    await _refresh();
    if (!mounted) return;
    _toast(
      granted ? 'Camera permission granted' : 'Camera permission denied',
      error: !granted,
    );
  }

  Future<void> _openDeveloperSettings() async {
    final opened = await LocationService.openDeveloperSettings();
    if (!mounted) return;
    if (!opened) _toast('Could not open Developer Options', error: true);
  }

  Future<void> _testNotification() async {
    try {
      await LocationService.showArrivalNotification(
        'Test notification',
        'Notification trigger works',
      );
      if (mounted) _toast('Test notification sent');
    } catch (_) {
      if (mounted) _toast('Notification channel unavailable', error: true);
    }
  }

  Future<void> _resetLocation() async {
    final sim = context.read<SimulationController>();
    final result = await sim.resetLocation();
    await _refresh();
    _toast(
      result.message ?? (result.success ? 'Location reset' : 'Reset failed'),
      error: !result.success,
    );
  }

  void _testToast(SimulationController sim) {
    if (!mounted) return;
    if (sim.showToasts) {
      _toast('Toast test — UI toasts are enabled');
    } else {
      _toast('Toast test — toasts are currently disabled', error: true);
    }
  }

  // -------------------------------------------------------------------- ui

  static String _intervalLabel(int ms) {
    if (ms % 1000 == 0) return '${ms ~/ 1000} s';
    final seconds = ms / 1000;
    return seconds == seconds.roundToDouble()
        ? '${seconds.round()} s'
        : '${seconds.toStringAsFixed(1)} s';
  }

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        leading: Padding(
          padding: const EdgeInsets.all(10),
          child: Image.asset('assets/branding/relocation.png'),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _card(
                title: 'Simulation',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Publish interval',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),

                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final ms
                            in SimulationConstants.publishIntervalOptionsMs)
                          ChoiceChip(
                            label: Text(_intervalLabel(ms)),
                            selected: sim.publishIntervalMs == ms,
                            onSelected: (_) => sim.setPublishInterval(ms),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Text(
                          'Target speed',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const Spacer(),
                        Text(
                          '${sim.speedKmh.toStringAsFixed(0)} km/h',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      value: sim.speedKmh.clamp(
                        sim.minSpeedKmh,
                        sim.maxSpeedKmh,
                      ),
                      min: sim.minSpeedKmh,
                      max: sim.maxSpeedKmh,
                      divisions: ((sim.maxSpeedKmh - sim.minSpeedKmh) * 2)
                          .round(),
                      label: '${sim.speedKmh.toStringAsFixed(0)} km/h',
                      onChanged: sim.setSpeedKmh,
                    ),
                    Text(
                      'Allowed range ${sim.minSpeedKmh.toStringAsFixed(0)}–'
                      '${sim.maxSpeedKmh.toStringAsFixed(0)} km/h for '
                      '${sim.vehicleType.label} (fixed per vehicle).',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _card(
                title: 'Map',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Map style',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('3D (buildings)'),
                          selected: sim.mapStyle == MapStyle.threeD,
                          onSelected: (_) => sim.setMapStyle(MapStyle.threeD),
                        ),
                        ChoiceChip(
                          label: const Text('Light'),
                          selected: sim.mapStyle == MapStyle.light,
                          onSelected: (_) => sim.setMapStyle(MapStyle.light),
                        ),
                        ChoiceChip(
                          label: const Text('Dark'),
                          selected: sim.mapStyle == MapStyle.dark,
                          onSelected: (_) => sim.setMapStyle(MapStyle.dark),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Camera follow'),
                      value: sim.cameraFollow,
                      onChanged: sim.setCameraFollow,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _card(
                title: 'Location',
                child: Builder(
                  builder: (context) {
                    final hasFix =
                        sim.current.latitude != 0 || sim.current.longitude != 0;
                    final source = sim.mockActive
                        ? 'Relocation (active)'
                        : (sim.realDeviceLocation != null
                              ? 'Real device location'
                              : 'Default');
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Reset when Developer Options turn off',
                          ),
                          subtitle: const Text(
                            'Stop simulation and reset to a real GPS fix. Only when enabled; default off.',
                          ),
                          value: sim.resetOnDeveloperOff,
                          onChanged: sim.setResetOnDeveloperOff,
                        ),
                        if (sim.developerResetPending)
                          const Text(
                            'Simulation stopped; waiting for a real GPS fix to finish reset.',
                          ),
                        _infoRow('Position source', source),
                        _infoRow(
                          'Coordinates',
                          hasFix
                              ? '${sim.current.latitude.toStringAsFixed(5)}, '
                                    '${sim.current.longitude.toStringAsFixed(5)}'
                              : 'No fix yet',
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Reset snaps the simulated position back to your '
                          'real location (a running session is re-synced '
                          'in place).',
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: _resetLocation,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.deepPurple,
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(Icons.my_location, size: 16),
                            label: const Text('Reset location'),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              _card(
                title: 'Notifications',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Arrival notifications'),
                      value: sim.notificationsEnabled,
                      onChanged: sim.setNotificationsEnabled,
                    ),
                    _infoRow(
                      'Notification permission',
                      _notificationPermission,
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _requestNotificationPermission,
                            child: const Text('Grant permission'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: _testNotification,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.deepPurple,
                              foregroundColor: Colors.white,
                            ),
                            icon: const Icon(
                              Icons.notifications_active,
                              size: 16,
                            ),
                            label: const Text('Test'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _card(
                title: 'UI',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Toast messages'),
                      value: sim.showToasts,
                      onChanged: sim.setShowToasts,
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => _testToast(sim),
                        icon: const Icon(Icons.chat_bubble_outline, size: 16),
                        label: const Text('Show test toast'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: const Icon(Icons.checklist),
                title: const Text('Device setup guide'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SetupGate(guideOnly: true),
                  ),
                ),
              ),
              _card(
                title: 'Permissions & device',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _infoRow('Location permission', _locationPermission),
                    _infoRow('Camera permission', _cameraPermission),
                    _infoRow(
                      'Selected app',
                      _mockAppSelected ? 'SELECTED' : 'NOT SELECTED',
                    ),
                    _infoRow('Relocation service', _mockActive ? 'ON' : 'OFF'),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _requestLocationPermission,
                            child: const Text('Request permission'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _requestCameraPermission,
                            child: const Text('Camera'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => openAppSettings(),
                        child: const Text('App settings'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _openDeveloperSettings,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.deepPurple,
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.settings, size: 16),
                        label: Text('Open Developer Options'),
                      ),
                    ),
                    if (sim.state != SimulationState.idle) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Simulation: ${sim.state.label}',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Map data © OpenStreetMap contributors · '
                'Tiles © OpenFreeMap',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card({required String title, required Widget child}) {
    return Card(
      elevation: 1,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(label, style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          Expanded(flex: 3, child: Text(value, textAlign: TextAlign.end)),
        ],
      ),
    );
  }
}
