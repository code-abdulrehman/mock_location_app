import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/location_service.dart';
import '../services/permission_service.dart';

class LocationScreen extends StatefulWidget {
  const LocationScreen({super.key});

  @override
  State<LocationScreen> createState() => _LocationScreenState();
}

class _LocationScreenState extends State<LocationScreen> {
  static const Duration _pollInterval = Duration(seconds: 3);

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _latController =
      TextEditingController(text: '24.8607');
  final TextEditingController _lngController =
      TextEditingController(text: '67.0011');

  double currentLat = 0.0;
  double currentLng = 0.0;
  bool hasLocationFix = false;

  String permissionText = 'CHECKING...';
  bool mockAppSelected = false;
  bool isMockActive = false;
  bool isLoading = false;

  String errorMsg = '';
  String infoMsg = '';

  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _bootstrap();
    _pollTimer = Timer.periodic(_pollInterval, (_) => _pollStatus());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _latController.dispose();
    _lngController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- lifecycle

  Future<void> _bootstrap() async {
    await _refreshPermissionText();
    await _refreshMockAppSelected();
    await _refreshCurrentLocation();
    await _refreshMockStatus();
  }

  Future<void> _pollStatus() async {
    await _refreshCurrentLocation();
    await _refreshMockStatus();
    await _refreshMockAppSelected();
  }

  Future<void> _refreshPermissionText() async {
    final text = await PermissionService.describeLocationPermission();
    if (!mounted) return;
    setState(() => permissionText = text);
  }

  Future<void> _refreshCurrentLocation({bool reportErrors = false}) async {
    try {
      final data = await LocationService.getCurrentLocation();
      if (!mounted) return;
      final lat = (data['latitude'] as num?)?.toDouble();
      final lng = (data['longitude'] as num?)?.toDouble();
      if (lat == null || lng == null) return;
      setState(() {
        currentLat = lat;
        currentLng = lng;
        hasLocationFix = true;
      });
    } on PlatformException catch (e) {
      if (!mounted || !reportErrors || e.code == 'BUSY') return;
      setState(() => errorMsg = e.message ?? 'Unable to read the location');
    } catch (_) {
      // Polling must never throw (e.g. missing plugin during tests).
    }
  }

  Future<void> _refreshMockStatus() async {
    try {
      final active = await LocationService.getMockLocationStatus();
      if (!mounted) return;
      setState(() => isMockActive = active);
    } catch (_) {
      if (!mounted) return;
      setState(() => isMockActive = false);
    }
  }

  Future<void> _refreshMockAppSelected() async {
    try {
      final selected = await LocationService.isMockLocationAppSelected();
      if (!mounted) return;
      setState(() => mockAppSelected = selected);
    } catch (_) {
      if (!mounted) return;
      setState(() => mockAppSelected = false);
    }
  }

  // ----------------------------------------------------------------- actions

  (double, double)? _validatedCoordinates() {
    if (!(_formKey.currentState?.validate() ?? false)) {
      setState(() => errorMsg = 'Fix the highlighted fields and try again.');
      return null;
    }
    setState(() => errorMsg = '');
    return (
      double.parse(_latController.text.trim()),
      double.parse(_lngController.text.trim()),
    );
  }

  Future<void> _onPrimaryPressed() async {
    final coords = _validatedCoordinates();
    if (coords == null) return;

    setState(() {
      isLoading = true;
      errorMsg = '';
      infoMsg = '';
    });

    try {
      if (!await PermissionService.requestLocationPermission()) {
        await _refreshPermissionText();
        setState(() {
          permissionText = 'DENIED';
          errorMsg =
              'Location permission is required. Enable it in system settings '
              '(Apps -> Mock Location Tester -> Permissions -> Location).';
        });
        return;
      }
      await _refreshPermissionText();
      await PermissionService.requestNotificationPermission();

      final selected = await LocationService.isMockLocationAppSelected();
      if (!mounted) return;
      setState(() => mockAppSelected = selected);
      if (!selected) {
        setState(() =>
            errorMsg = 'This app is not selected as the mock location app.\n\n'
                'Go to: Developer Options -> Select mock location app -> '
                'select "Mock Location Tester", then press Change Location '
                'again.');
        return;
      }

      if (isMockActive) {
        await LocationService.updateMockLocation(coords.$1, coords.$2);
        if (!mounted) return;
        setState(() => infoMsg =
            'Coordinates updated to ${coords.$1.toStringAsFixed(5)}, '
            '${coords.$2.toStringAsFixed(5)}');
      } else {
        await LocationService.startMockLocation(coords.$1, coords.$2);
        if (!mounted) return;
        setState(() {
          isMockActive = true;
          infoMsg = 'Mock location started at ${coords.$1.toStringAsFixed(5)}, '
              '${coords.$2.toStringAsFixed(5)}';
        });
      }
    } on PlatformException catch (e) {
      if (!mounted) return;
      if (e.code == 'MOCK_APP_NOT_SELECTED') {
        setState(() => mockAppSelected = false);
      }
      if (e.code == 'PERMISSION_DENIED') {
        await _refreshPermissionText();
      }
      setState(() => errorMsg = e.message ?? 'Unable to start mock location');
    } catch (e) {
      if (!mounted) return;
      setState(() => errorMsg = 'Unexpected error: $e');
    } finally {
      if (mounted) {
        setState(() => isLoading = false);
      }
      await _refreshMockStatus();
    }
  }

  Future<void> _onStopPressed() async {
    setState(() {
      isLoading = true;
      errorMsg = '';
      infoMsg = '';
    });

    try {
      await LocationService.stopMockLocation();
      if (!mounted) return;
      setState(() {
        isMockActive = false;
        infoMsg = 'Mock location stopped. Normal location providers restored.';
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() => errorMsg = e.message ?? 'Unable to stop mock location');
    } catch (e) {
      if (!mounted) return;
      setState(() => errorMsg = 'Unexpected error: $e');
    } finally {
      if (mounted) {
        setState(() => isLoading = false);
      }
      await _refreshMockStatus();
    }
  }

  Future<void> _onRefreshPressed() async {
    await _refreshPermissionText();
    await _refreshCurrentLocation(reportErrors: true);
    await _refreshMockStatus();
    await _refreshMockAppSelected();
  }

  Future<void> _openDeveloperSettings() async {
    try {
      final opened = await LocationService.openDeveloperSettings();
      if (!mounted) return;
      if (!opened) {
        setState(() =>
            errorMsg = 'Could not open Developer Options on this device.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => errorMsg = 'Could not open Developer Options: $e');
    }
  }

  // -------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mock Location Tester'),
        backgroundColor: Colors.deepPurple,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: isLoading ? null : _onRefreshPressed,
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
                title: 'Current Device Location',
                child: Column(
                  children: [
                    _infoRow(
                      'Latitude',
                      hasLocationFix ? currentLat.toStringAsFixed(6) : '--',
                    ),
                    _infoRow(
                      'Longitude',
                      hasLocationFix ? currentLng.toStringAsFixed(6) : '--',
                    ),
                    _infoRow('Permission Status', permissionText),
                    _infoRow(
                      'Mock Location App',
                      mockAppSelected ? 'SELECTED' : 'NOT SELECTED',
                    ),
                    _infoRow('Mock Status', isMockActive ? 'ON' : 'OFF'),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _card(
                title: 'Custom Location Inputs',
                child: Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      TextFormField(
                        controller: _latController,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true, signed: true),
                        decoration: const InputDecoration(
                          labelText: 'Latitude',
                          border: OutlineInputBorder(),
                          helperText: 'Range: -90 to 90',
                        ),
                        validator: _validateLatitude,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _lngController,
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true, signed: true),
                        decoration: const InputDecoration(
                          labelText: 'Longitude',
                          border: OutlineInputBorder(),
                          helperText: 'Range: -180 to 180',
                        ),
                        validator: _validateLongitude,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (errorMsg.isNotEmpty) _banner(errorMsg, Colors.red.shade50, Colors.red),
              if (infoMsg.isNotEmpty)
                _banner(infoMsg, Colors.green.shade50, Colors.green.shade800),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: isLoading ? null : _onPrimaryPressed,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        backgroundColor:
                            isMockActive ? Colors.orange : Colors.deepPurple,
                        foregroundColor: Colors.white,
                      ),
                      child: isLoading
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              isMockActive
                                  ? 'Update Coordinates'
                                  : 'Change Location',
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed:
                          isLoading || !isMockActive ? null : _onStopPressed,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: Colors.red.shade100,
                      ),
                      child: const Text('Stop Mock'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isMockActive
                      ? Colors.green.shade50
                      : Colors.grey.shade200,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isMockActive ? Colors.green : Colors.grey,
                  ),
                ),
                child: Text(
                  'Mock Location: ${isMockActive ? "ON" : "OFF"}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                    color: isMockActive ? Colors.green.shade800 : Colors.grey,
                  ),
                ),
              ),
              if (!mockAppSelected) ...[
                const SizedBox(height: 16),
                _card(
                  title: 'Mock Location App Not Selected',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Android only allows a selected app to inject mock '
                        'locations.\n\n'
                        '1. Enable Developer Options (tap Build number 7 times '
                        'in Settings -> About phone).\n'
                        '2. Open Developer Options.\n'
                        '3. Tap "Select mock location app".\n'
                        '4. Select "Mock Location Tester".',
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: isLoading ? null : _openDeveloperSettings,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.deepPurple,
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.settings),
                        label: const Text('Open Developer Settings'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  // ----------------------------------------------------------------- helpers

  static String? _validateLatitude(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Latitude is required';
    final parsed = double.tryParse(text);
    if (parsed == null) return 'Enter a valid number';
    if (parsed < -90 || parsed > 90) return 'Must be between -90 and 90';
    return null;
  }

  static String? _validateLongitude(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return 'Longitude is required';
    final parsed = double.tryParse(text);
    if (parsed == null) return 'Enter a valid number';
    if (parsed < -180 || parsed > 180) return 'Must be between -180 and 180';
    return null;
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
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.deepPurple,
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(value, textAlign: TextAlign.end),
          ),
        ],
      ),
    );
  }

  Widget _banner(String text, Color background, Color foreground) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: foreground.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(color: foreground),
      ),
    );
  }
}
