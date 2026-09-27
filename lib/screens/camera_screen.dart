import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';
import '../services/camera_stamp_composer.dart';
import '../services/map_service.dart';
import '../services/permission_service.dart';

/// Cam tab (spec addition): a photo card whose picture carries the stamped
/// latitude/longitude, the device's real location, the date-time and a
/// small map image attached bottom-center. A "Current location" toggle
/// keeps the stamp in sync with the live (mock) position; the side panel
/// sets coordinates and date-time manually.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key, required this.visible});

  /// Whether this tab is the active one (IndexedStack keeps every tab
  /// alive; the camera must only run while visible).
  final bool visible;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  static bool get _inFlutterTest =>
      Platform.environment.containsKey('FLUTTER_TEST');

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  late final SimulationController _sim;

  CameraController? _camera;
  bool _cameraTried = false;
  MapLibreMapController? _miniMap;

  bool _panelOpen = false;
  bool _useCurrentLocation = true;
  late double _lat;
  late double _lng;
  late DateTime _when;

  Uint8List? _captured;
  String? _capturedPath;
  bool _capturing = false;

  final TextEditingController _latField = TextEditingController();
  final TextEditingController _lngField = TextEditingController();
  final GlobalKey<FormState> _panelFormKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _sim = context.read<SimulationController>();
    _when = DateTime.now();
    _seedFromCenter();
    _sim.fix.addListener(_onFixChanged);
    if (widget.visible) _scheduleCameraStart();
  }

  @override
  void didUpdateWidget(covariant CameraScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      _scheduleCameraStart();
    } else if (!widget.visible && oldWidget.visible) {
      // Free the camera device while the tab is hidden.
      _disposeCamera();
    }
  }

  @override
  void dispose() {
    _sim.fix.removeListener(_onFixChanged);
    _disposeCamera();
    _latField.dispose();
    _lngField.dispose();
    super.dispose();
  }

  // ----------------------------------------------------------------- camera

  void _scheduleCameraStart() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.visible) _startCamera();
    });
  }

  Future<void> _startCamera() async {
    if (_inFlutterTest || _cameraTried) return;
    _cameraTried = true;
    final granted = await PermissionService.requestCameraPermission();
    if (!granted || !mounted || !widget.visible) return;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) return;
      var chosen = cameras.first;
      for (final description in cameras) {
        if (description.lensDirection == CameraLensDirection.back) {
          chosen = description;
          break;
        }
      }
      final controller = CameraController(
        chosen,
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted || !widget.visible) {
        await controller.dispose();
        return;
      }
      setState(() => _camera = controller);
    } catch (_) {
      // Preview unavailable: the placeholder explains it; stamps still work.
    }
  }

  void _disposeCamera() {
    final controller = _camera;
    _camera = null;
    if (controller == null) return;
    unawaited(_safeDispose(controller));
  }

  Future<void> _safeDispose(CameraController controller) async {
    try {
      await controller.dispose();
    } catch (_) {
      // The platform side may already be gone.
    }
  }

  // ------------------------------------------------------------------ state

  String _fmt(double value) => value.toStringAsFixed(5);

  void _seedFromCenter() {
    final center = _sim.mapCenter;
    _lat = center.latitude;
    _lng = center.longitude;
    _latField.text = _fmt(_lat);
    _lngField.text = _fmt(_lng);
  }

  void _onFixChanged() {
    if (!mounted || !widget.visible || !_useCurrentLocation) return;
    setState(_seedFromCenter);
    _syncMiniCamera();
  }

  void _setUseCurrentLocation(bool value) {
    setState(() {
      _useCurrentLocation = value;
      if (value) _seedFromCenter();
    });
    if (value) _syncMiniCamera();
  }

  Future<void> _applyPanel() async {
    if (!(_panelFormKey.currentState?.validate() ?? false)) return;
    setState(() {
      _useCurrentLocation = false;
      _lat = double.parse(_latField.text.trim());
      _lng = double.parse(_lngField.text.trim());
    });
    _syncMiniCamera();
    if (_sim.showToasts) _sim.showToast('Stamp location updated');
  }

  void _syncMiniCamera() {
    final mini = _miniMap;
    if (mini == null || _inFlutterTest) return;
    mini.moveCamera(
      CameraUpdate.newLatLng(LatLng(_lat, _lng)),
    ).catchError((Object _) => false);
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _when,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _when = DateTime(picked.year, picked.month, picked.day, _when.hour, _when.minute);
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_when),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _when = DateTime(_when.year, _when.month, _when.day, picked.hour, picked.minute);
    });
  }

  // ------------------------------------------------------------- text blocks

  String get _latitudeText => 'lat  ${_fmt(_lat)}';

  String get _longitudeText => 'long  ${_fmt(_lng)}';

  String get _realLocationText {
    final real = _sim.realDeviceLocation;
    if (real == null) return 'Real location unavailable';
    return 'Real: ${_fmt(real.latitude)}, ${_fmt(real.longitude)}';
  }

  String _padded(int value) => value.toString().padLeft(2, '0');

  String get _dateTimeText {
    return '${_padded(_when.day)} ${_months[_when.month - 1]} ${_when.year}'
        '  ·  ${_padded(_when.hour)}:${_padded(_when.minute)}';
  }

  // ---------------------------------------------------------------- capture

  Future<void> _capture() async {
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      Uint8List? frame;
      final camera = _camera;
      if (camera != null && camera.value.isInitialized) {
        try {
          final shot = await camera.takePicture();
          frame = await shot.readAsBytes();
        } catch (_) {
          // Preview failure: fall back to the dark background.
        }
      }

      Uint8List? mapShot;
      try {
        mapShot = await _miniMap?.takeSnapshot(width: 320, height: 240);
      } catch (_) {
        // Mini map not ready: the stamp ships without the thumbnail.
      }

      final bytes = await composeStamp(
        frame: frame,
        mapImage: mapShot,
        latitudeText: _latitudeText,
        longitudeText: _longitudeText,
        realLocationText: _realLocationText,
        dateTimeText: _dateTimeText,
      );
      if (bytes == null) {
        if (mounted && _sim.showToasts) {
          _sim.showToast('Could not compose the stamped photo', error: true);
        }
        return;
      }

      String? path;
      try {
        final dir = await getApplicationDocumentsDirectory();
        final file = File(
          '${dir.path}/cam_stamp_'
          '${DateTime.now().millisecondsSinceEpoch}.png',
        );
        await file.writeAsBytes(bytes, flush: true);
        path = file.path;
      } catch (_) {
        // No file system (tests): keep the picture in memory only.
      }
      if (!mounted) return;
      setState(() {
        _captured = bytes;
        _capturedPath = path;
      });
      if (_sim.showToasts) {
        _sim.showToast(
          path != null ? 'Stamped photo saved' : 'Stamped photo captured',
        );
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Location stamp camera'),
        actions: [
          IconButton(
            tooltip: _panelOpen ? 'Hide stamp panel' : 'Show stamp panel',
            icon: Icon(_panelOpen ? Icons.tune : Icons.tune_outlined),
            onPressed: () => setState(() => _panelOpen = !_panelOpen),
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(child: _buildCard(context)),
          // The side panel floats over the card so the viewfinder keeps the
          // full width on narrow phones (spec sketch: side panel on demand).
          if (_panelOpen)
            Positioned(
              top: 0,
              bottom: 0,
              right: 0,
              child: _buildPanel(context),
            ),
        ],
      ),
    );
  }

  Widget _buildCard(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top row: latitude | longitude (live stamp values).
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _latitudeText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Text(
                    _longitudeText,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Viewfinder with the small map image attached bottom-center.
              SizedBox(
                height: 300,
                child: Stack(
                  children: [
                    Positioned.fill(child: _buildViewfinder()),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _buildMiniMap(),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // Real location + current-location toggle.
              Row(
                children: [
                  const Icon(Icons.location_on, size: 14, color: Colors.amber),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _realLocationText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                  const Text(
                    'Current',
                    style: TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                  Switch(
                    value: _useCurrentLocation,
                    onChanged: _setUseCurrentLocation,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ],
              ),
              // Date-time row.
              Row(
                children: [
                  const Icon(Icons.schedule, size: 14, color: Colors.white54),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _dateTimeText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // Capture / retake.
              if (_captured == null)
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: _capturing ? null : _capture,
                    icon: const Icon(Icons.camera_alt, size: 16),
                    label: Text(_capturing ? 'Working…' : 'Capture'),
                  ),
                )
              else ...[
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(
                    onPressed: () => setState(() {
                      _captured = null;
                      _capturedPath = null;
                    }),
                    child: const Text('Retake'),
                  ),
                ),
                if (_capturedPath != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _capturedPath!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, color: Colors.white38),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildViewfinder() {
    final captured = _captured;
    if (captured != null) {
      return Image.memory(captured, fit: BoxFit.cover, gaplessPlayback: true);
    }
    final camera = _camera;
    if (camera != null && camera.value.isInitialized) {
      return CameraPreview(camera);
    }
    return Container(
      color: const Color(0xFF101820),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.photo_camera_outlined,
              size: 36, color: Colors.white24),
          const SizedBox(height: 6),
          Text(
            _inFlutterTest
                ? 'Camera preview (test placeholder)'
                : (_cameraTried
                    ? 'Camera unavailable — stamps still work'
                    : 'Starting camera…'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _buildMiniMap() {
    return Container(
      width: 132,
      height: 96,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white70, width: 1.5),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: _inFlutterTest
          ? Container(
              color: Colors.blueGrey.shade100,
              child: const Icon(Icons.map, size: 22, color: Colors.blueGrey),
            )
          : MapLibreMap(
              styleString: MapService.styleUrl(_sim.mapStyle),
              initialCameraPosition: CameraPosition(
                target: LatLng(_lat, _lng),
                zoom: 15.5,
              ),
              onMapCreated: (controller) => _miniMap = controller,
              scrollGesturesEnabled: false,
              zoomGesturesEnabled: false,
              rotateGesturesEnabled: false,
              tiltGesturesEnabled: false,
              compassEnabled: false,
              logoEnabled: false,
              myLocationEnabled: false,
            ),
    );
  }

  Widget _buildPanel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 260,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(left: BorderSide(color: scheme.outlineVariant)),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 8),
        ],
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Form(
          key: _panelFormKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Stamp settings',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _latField,
                enabled: !_useCurrentLocation,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Latitude',
                  hintText: '-90 to 90',
                  isDense: true,
                ),
                validator: (value) {
                  final parsed = double.tryParse((value ?? '').trim());
                  if (parsed == null) return 'Enter a number';
                  if (parsed < -90 || parsed > 90) return 'Must be -90 to 90';
                  return null;
                },
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _lngField,
                enabled: !_useCurrentLocation,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Longitude',
                  hintText: '-180 to 180',
                  isDense: true,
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
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.event, size: 16),
                label: Text(
                  '${_when.day.toString().padLeft(2, '0')} '
                  '${_months[_when.month - 1]} ${_when.year}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _pickTime,
                icon: const Icon(Icons.schedule, size: 16),
                label: Text(
                  '${_when.hour.toString().padLeft(2, '0')}:'
                  '${_when.minute.toString().padLeft(2, '0')}',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: () => _setUseCurrentLocation(true),
                icon: const Icon(Icons.my_location, size: 16),
                label: const Text('Use current'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _applyPanel,
                child: const Text('Apply'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Current location',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  Switch(
                    value: _useCurrentLocation,
                    onChanged: _setUseCurrentLocation,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
