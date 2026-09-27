import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/location_service.dart';
import '../services/permission_service.dart';

class LocationScreen extends StatefulWidget {
  const LocationScreen({super.key});

  @override
  State<LocationScreen> createState() => _LocationScreenState();
}

class _LocationScreenState extends State<LocationScreen> {
  double currentLat = 0.0;
  double currentLng = 0.0;
  double inputLat = 24.8607;
  double inputLng = 67.0011;
  bool isMockActive = false;
  String permissionStatusText = 'Unknown';
  String mockStatusText = 'OFF';
  bool isLoading = false;
  String errorMsg = '';

  final latCtrl = TextEditingController(text: '24.8607');
  final lngCtrl = TextEditingController(text: '67.0011');

  @override
  void initState() {
    super.initState();
    _loadInitialState();
  }

  Future<void> _loadInitialState() async {
    await _updatePermissionText();
    await _fetchCurrentLocation();
    await _checkMockStatus();
  }

  Future<void> _updatePermissionText() async {
    final granted = await PermissionService.hasLocationPermission();
    setState(() {
      permissionStatusText = granted ? 'GRANTED' : 'DENIED';
    });
  }

  Future<void> _fetchCurrentLocation() async {
    try {
      final data = await LocationService.getCurrentLocation();
      final lat = (data['latitude'] as num?)?.toDouble() ?? 0.0;
      final lngVal = (data['longitude'] as num?)?.toDouble() ?? 0.0;
      setState(() {
        currentLat = lat;
        currentLng = lngVal;
      });
    } catch (e) {
      setState(() {
        currentLat = 0.0;
        currentLng = 0.0;
        errorMsg = 'Failed to fetch current location';
      });
    }
  }

  Future<void> _checkMockStatus() async {
    try {
      final active = await LocationService.getMockLocationStatus();
      setState(() {
        isMockActive = active;
        mockStatusText = active ? 'ON' : 'OFF';
      });
    } catch (e) {
      setState(() {
        isMockActive = false;
        mockStatusText = 'OFF';
      });
    }
  }

  bool _checkInputs() {
    final latStr = latCtrl.text.trim();
    final lngStr = lngCtrl.text.trim();
    if (latStr.isEmpty || lngStr.isEmpty) {
      setState(() => errorMsg = 'Latitude and Longitude required');
      return false;
    }
    final latVal = double.tryParse(latStr);
    final lngVal = double.tryParse(lngStr);
    if (latVal == null || lngVal == null) {
      setState(() => errorMsg = 'Invalid number format');
      return false;
    }
    if (latVal < -90 || latVal > 90) {
      setState(() => errorMsg = 'Latitude must be between -90 and 90');
      return false;
    }
    if (lngVal < -180 || lngVal > 180) {
      setState(() => errorMsg = 'Longitude must be between -180 and 180');
      return false;
    }
    setState(() => errorMsg = '');
    return true;
  }

  Future<void> _startMock() async {
    if (!_checkInputs()) return;
    final granted = await PermissionService.requestLocationPermission();
    if (!granted) {
      setState(() {
        errorMsg = 'Location permission required';
        permissionStatusText = 'DENIED';
      });
      return;
    }
    setState(() => isLoading = true);
    try {
      final latVal = double.parse(latController.text.trim());
      final lngVal = double.parse(lngController.text.trim());
      final ok = await LocationService.startMockLocation(latVal, lngVal);
      if (ok) {
        setState(() {
          isMockActive = true;
          mockStatusText = 'ON';
          inputLat = latVal;
          inputLng = lngVal;
          errorMsg = '';
        });
      } else {
        setState(() => errorMsg = 'Failed to start mock. Check Developer Options > Select mock location app');
      }
    } catch (e) {
      setState(() => errorMsg = 'Error: $e');
    } finally {
      setState(() => isLoading = false);
    }
  }

  Future<void> _updateMock() async {
    if (!_checkInputs()) return;
    if (!isMockActive) {
      await _startMock();
      return;
    }
    setState(() => isLoading = true);
    try {
      final latVal = double.parse(latController.text.trim());
      final lngVal = double.parse(lngController.text.trim());
      final ok = await LocationService.updateMockLocation(latVal, lngVal);
      if (ok) {
        setState(() {
          inputLat = latVal;
          inputLng = lngVal;
          errorMsg = '';
        });
      } else {
        setState(() => errorMsg = 'Failed to update mock location');
      }
    } catch (e) {
      setState(() => errorMsg = 'Error: $e');
    } finally {
      setState(() => isLoading = false);
    }
  }

  Future<void> _stopMock() async {
    setState(() => isLoading = true);
    try {
      final ok = await LocationService.stopMockLocation();
      setState(() {
        isMockActive = !ok ? true : false;
        mockStatusText = ok ? 'OFF' : 'ON';
      });
    } catch (e) {
      setState(() => errorMsg = 'Stop error: $e');
    } finally {
      setState(() => isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mock Location Tester'),
        backgroundColor: Colors.deepPurple,
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _sectionTitle('Current Device Location'),
              _infoRow('Latitude', '$currentLat'),
              _infoRow('Longitude', '$currentLng'),
              _infoRow('Permission Status', permissionStatusText),
              _infoRow('Mock Status', mockStatusText),
              const SizedBox(height: 24),
              _sectionTitle('Custom Location Inputs'),
              TextField(
                controller: latController,
                decoration: const InputDecoration(
                  labelText: 'Latitude',
                  border: OutlineInputBorder(),
                  helperText: 'Range: -90 to 90',
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: lngCtrl,
                decoration: const InputDecoration(
                  labelText: 'Longitude',
                  border: OutlineInputBorder(),
                  helperText: 'Range: -180 to 180',
                ),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
              ),
              const SizedBox(height: 24),
              if (errorMsg.isNotEmpty)
                Container(
                  padding: const EdgeInsets.all(12),
                  color: Colors.red.shade50,
                  child: Text(
                    errorMsg,
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: isLoading ? null : (isMockActive ? _updateMock : _startMock),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: isMockActive ? Colors.orange : Colors.deepPurple,
                      ),
                      child: isLoading
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                          : Text(isMockActive ? 'Update Mock Location' : 'Change Location'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: isLoading || !isMockActive ? null : _stopMock,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                      ),
                      child: const Text('Stop Mock Location'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Mock Location: ${isMockActive ? "ON" : "OFF"}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isMockActive ? Colors.green : Colors.grey,
                  fontSize: 18,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Note: Go to Developer Options > Select mock location app > Select this app',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 8.0, bottom: 8.0),
      child: Text(
        text,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.deepPurple),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        children: [
          Expanded(flex: 2, child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
          Expanded(flex: 3, child: Text(value, textAlign: TextAlign.end)),
        ],
      ),
    );
  }

  @override
  void dispose() {
    latCtrl.dispose();
    lngCtrl.dispose();
    super.dispose();
  }
}
