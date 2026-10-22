import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';
import '../feature/virtualcamera/virtual_camera_controller.dart';
import '../feature/virtualcamera/camera_virtual_preview.dart';
import '../services/camera_stamp_composer.dart';
import '../services/camera_session.dart';
import '../services/gallery_service.dart';
import '../services/location_service.dart';
import '../services/map_service.dart';
import '../services/permission_service.dart';
import '../widgets/gps_stamp_overlay.dart';

/// Cam tab: a full-screen GPS stamp camera (spec §5).
///
/// - Portrait: viewfinder fills the stage, controls in a bottom bar.
///   Landscape: viewfinder + a right-hand control rail. Never stretched —
///   the preview sits in an aspect box, not in a distorted fill.
/// - The compact GPS card (map / coordinates / address / date-time / GPS
///   indicator) is overlaid live over the preview and burned into the saved
///   photo through the same shared [StampLayout] math (spec §6).
/// - Capture takes a real frame at the camera's maximum resolution, freezes
///   the stamp data at the press moment, composes it in image space and only
///   reports success after the gallery write completed (spec §7-§8).
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key, required this.visible, this.virtualCamera});
  final VirtualCameraController? virtualCamera;

  /// Whether this tab is the active one (IndexedStack keeps every tab
  /// alive; the camera must only run while visible).
  final bool visible;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  static bool get _inFlutterTest =>
      Platform.environment.containsKey('FLUTTER_TEST');

  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  late final SimulationController _sim;

  late final CameraSession<CameraController> _session;
  CameraController? get _camera => _session.value;
  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  String? _captureError;
  final _virtualPreview = GlobalKey<CameraVirtualPreviewState>();
  bool get _virtualOn => widget.virtualCamera?.enabled == true;
  String? _sourceSignature;
  Map<String, Object?>? _simulatedCapture;

  void _virtualChanged() {
    final source = widget.virtualCamera;
    final signature =
        '${source?.enabled}:${source?.media?['path']}:${source?.rotation}:${source?.mirror}';
    if (_sourceSignature != signature) {
      _sourceSignature = signature;
      _captured = null;
      _savedPath = null;
      _captureError = null;
      if (_virtualOn) {
        unawaited(_disposeCamera());
      } else if (widget.visible && _foreground) {
        _scheduleCameraStart();
      }
    }
    if (mounted) setState(() {});
  }

  bool _foreground = true;
  String? get _cameraError =>
      _captureError ??
      (_virtualOn || _session.error == null
          ? null
          : 'Camera could not start. Tap Retry camera.');
  MapLibreMapController? _miniMap;

  bool _panelOpen = false;
  bool _useCurrentLocation = true;
  late double _lat;
  late double _lng;

  /// Manual date-time override; null = the live clock (device timezone).
  DateTime? _manualWhen;

  /// Last reverse-geocoded line + the 4-decimal coordinate key it belongs to.
  String? _address;
  String? _addressKey;

  /// The stamped photo (PNG bytes) currently shown after a capture.
  Uint8List? _captured;
  String? _savedPath;
  String? _pendingFileName;
  bool _capturing = false;
  bool _saveFailed = false;

  final TextEditingController _latField = TextEditingController();
  final TextEditingController _lngField = TextEditingController();
  final GlobalKey<FormState> _panelFormKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session = CameraSession(
      open: _initializeCamera,
      release: (c) => c.dispose(),
    )..addListener(_cameraChanged);
    widget.virtualCamera?.addListener(_virtualChanged);
    _sim = context.read<SimulationController>();
    _seedFromCenter();
    _sim.fix.addListener(_onFixChanged);
    _refreshAddress();
    if (widget.visible) _scheduleCameraStart();
  }

  @override
  void didUpdateWidget(covariant CameraScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      _scheduleCameraStart();
    } else if (!widget.visible && oldWidget.visible) {
      // Free the camera device while the tab is hidden.
      unawaited(_disposeCamera());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (mounted) setState(() {});
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_disposeCamera());
    } else if (state == AppLifecycleState.resumed && widget.visible) {
      _scheduleCameraStart();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.virtualCamera?.removeListener(_virtualChanged);
    _sim.fix.removeListener(_onFixChanged);
    _session.removeListener(_cameraChanged);
    _session.dispose();
    _latField.dispose();
    _lngField.dispose();
    super.dispose();
  }

  // ----------------------------------------------------------------- camera

  void _scheduleCameraStart() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.visible) unawaited(_startCamera());
    });
  }

  void _cameraChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _startCamera() async {
    if (_inFlutterTest ||
        !mounted ||
        !widget.visible ||
        !_foreground ||
        _virtualOn) {
      return;
    }
    _captureError = null;
    await _session.start();
  }

  Future<CameraController> _initializeCamera() async {
    final granted = await PermissionService.requestCameraPermission();
    if (!granted) throw StateError('Camera permission denied');
    if (!mounted || !widget.visible || !_foreground || _virtualOn) {
      throw StateError('Camera session paused');
    }
    _cameras = await availableCameras();
    if (!mounted || !widget.visible || !_foreground || _virtualOn) {
      throw StateError('Camera session paused');
    }
    if (_cameras.isEmpty) throw StateError('No camera available');
    final chosen = _cameras[_cameraIndex % _cameras.length];
    // Some CameraX devices cannot negotiate the maximum stream on first open.
    // Dispose a failed native session fully before trying a supported high preset.
    for (final resolution in [ResolutionPreset.max, ResolutionPreset.high]) {
      final controller = CameraController(
        chosen,
        resolution,
        enableAudio: false,
      );
      try {
        await controller.initialize();
        return controller;
      } catch (_) {
        try {
          await controller.dispose();
        } catch (_) {}
        if (resolution == ResolutionPreset.high) rethrow;
      }
    }
    throw StateError('Camera unavailable');
  }

  Future<void> _flipCamera() async {
    if (_cameras.length < 2 || _capturing || _session.loading) return;
    await _disposeCamera();
    if (!mounted || !widget.visible || !_foreground) return;
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    await _startCamera();
  }

  Future<void> _disposeCamera() => _session.stop();

  // ------------------------------------------------------------------ state

  String _fmt(double value) => value.toStringAsFixed(5);

  String _padded(int value) => value.toString().padLeft(2, '0');

  DateTime get _when => _manualWhen ?? DateTime.now();

  StampOptions get _stampOptions => StampOptions(
    enabled: _sim.stampEnabled,
    showMap: _sim.stampShowMap,
    showCoordinates: _sim.stampShowCoords,
    showAddress: _sim.stampShowAddress,
    showDateTime: _sim.stampShowDateTime,
  );

  /// The stamp content for the CURRENT moment. Called once at capture time,
  /// so the frozen copy can never drift from what was on screen.
  StampData _stampData() {
    final when = _when;
    final key = _coordKey(_lat, _lng);
    return StampData(
      latitude: _lat.toStringAsFixed(6),
      longitude: _lng.toStringAsFixed(6),
      date: '${_padded(when.day)} ${_months[when.month - 1]} ${when.year}',
      time: '${_padded(when.hour)}:${_padded(when.minute)}',
      address: key == _addressKey ? _address : null,
      gpsValid: _lat != 0 || _lng != 0,
    );
  }

  static String _coordKey(double lat, double lng) =>
      '${lat.toStringAsFixed(4)},${lng.toStringAsFixed(4)}';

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
    _refreshAddress();
  }

  void _setUseCurrentLocation(bool value) {
    setState(() {
      _useCurrentLocation = value;
      if (value) _seedFromCenter();
    });
    if (value) {
      _syncMiniCamera();
      _refreshAddress();
    }
  }

  Future<void> _applyPanel() async {
    if (!(_panelFormKey.currentState?.validate() ?? false)) return;
    setState(() {
      _useCurrentLocation = false;
      _lat = double.parse(_latField.text.trim());
      _lng = double.parse(_lngField.text.trim());
    });
    _syncMiniCamera();
    _refreshAddress();
    if (_sim.showToasts) _sim.showToast('Stamp location updated');
  }

  /// Resolves the address line for the current coordinates. Cached per
  /// 4-decimal coordinate key, never blocks capture (spec §9: the stamp
  /// shows an address when one is available, and honestly omits it when not).
  void _refreshAddress() {
    if (_inFlutterTest) return;
    final key = _coordKey(_lat, _lng);
    if (key == _addressKey) return;
    _addressKey = key;
    unawaited(
      LocationService.reverseGeocode(_lat, _lng).then((line) {
        if (!mounted || key != _addressKey) return;
        setState(() => _address = line);
      }),
    );
  }

  void _syncMiniCamera() {
    final mini = _miniMap;
    if (mini == null || _inFlutterTest) return;
    mini
        .moveCamera(CameraUpdate.newLatLng(LatLng(_lat, _lng)))
        .catchError((Object _) => false);
  }

  Future<void> _pickDate() async {
    final current = _when;
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _manualWhen = DateTime(
        picked.year,
        picked.month,
        picked.day,
        current.hour,
        current.minute,
      );
    });
  }

  Future<void> _pickTime() async {
    final current = _when;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _manualWhen = DateTime(
        current.year,
        current.month,
        current.day,
        picked.hour,
        picked.minute,
      );
    });
  }

  void _toast(String message, {bool error = false}) {
    if (mounted && _sim.showToasts) _sim.showToast(message, error: error);
  }

  // --------------------------------------------------------------- capture

  Future<void> _capture() async {
    if (_capturing) return;
    final camera = _camera;
    if (!_virtualOn && (camera == null || !camera.value.isInitialized)) {
      _toast('Camera is not ready yet', error: true);
      return;
    }
    final simulated = _virtualOn;
    final eventTime = DateTime.now().millisecondsSinceEpoch;
    final position = _virtualPreview.currentState?.positionMs ?? 0;
    if (simulated &&
        (widget.virtualCamera?.media == null ||
            _virtualPreview.currentState?.ready != true)) {
      _toast(
        'Virtual source is not ready. Select valid media in Virtual Camera.',
        error: true,
      );
      return;
    }
    setState(() {
      _capturing = true;
      _captureError = null;
    });
    try {
      // 1. Freeze the stamp data at the capture moment.
      final data = _stampData();
      final options = _stampOptions;

      // 2. Decode the selected virtual source or take a physical camera frame.
      Uint8List frame;
      try {
        if (simulated) {
          final source = widget.virtualCamera!;
          final rendered = await virtualCameraChannel
              .invokeMapMethod<String, dynamic>('frame', {
                'positionMs': position,
                'rotation': source.rotation,
                'mirror': source.mirror,
              });
          frame = rendered?['bytes'] as Uint8List? ?? Uint8List(0);
          _simulatedCapture = {
            'captureTimeMs': eventTime,
            'originalDate': rendered?['originalDate'],
            'video': rendered?['video'] == true,
          };
        } else {
          _simulatedCapture = null;
          final shot = await camera!.takePicture();
          frame = await shot.readAsBytes();
          try {
            await File(shot.path).delete();
          } catch (_) {
            // Temp cleanup is best-effort.
          }
        }
      } on CameraException catch (e) {
        _toast('Capture failed — ${e.description ?? e.code}', error: true);
        return;
      }
      if (frame.isEmpty) {
        _toast('Capture failed — empty frame', error: true);
        return;
      }

      // 3. Map thumbnail (optional, never blocks the photo).
      Uint8List? mapShot;
      if (options.enabled && options.showMap) {
        try {
          mapShot = await _miniMap?.takeSnapshot(width: 480, height: 360);
        } catch (_) {
          // Mini map not ready: the stamp ships without the thumbnail.
        }
      }

      // 4. Burn the stamp into the pixels at the frame's native size
      //    (image-space layout — no crop, no resize).
      final photo = await composeStamp(
        frame: frame,
        mapImage: mapShot,
        data: data,
        options: options,
      );
      if (photo == null) {
        _toast('Could not compose the stamped photo', error: true);
        return;
      }
      if (!mounted) return;
      setState(() {
        _captured = photo.bytes;
        _pendingFileName =
            '${simulated ? 'simulated_stamp' : 'gps_stamp'}_$eventTime.jpg';
        _savedPath = null;
        _saveFailed = false;
      });

      // 5. Gallery write — success is only reported after the file exists.
      await _saveToGallery();
    } catch (_) {
      _toast(
        'Capture failed. Check the selected source and retry.',
        error: true,
      );
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _saveToGallery() async {
    final png = _captured;
    final name = _pendingFileName;
    if (png == null || name == null) return;
    try {
      final path = await GalleryService.savePhoto(
        png,
        fileName: name,
        simulated: _simulatedCapture,
      );
      if (!mounted) return;
      setState(() {
        _savedPath = path;
        _saveFailed = false;
      });
      _toast('Photo saved to gallery');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saveFailed = true);
      _toast('Photo captured but save failed — tap Retry save', error: true);
    }
  }

  void _retake() {
    setState(() {
      _captured = null;
      _savedPath = null;
      _pendingFileName = null;
      _saveFailed = false;
    });
  }

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(child: _buildStage(context)),
            if (_panelOpen) ...[
              // Tap-anywhere-outside closes the side panel (user request).
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _panelOpen = false),
                  child: const ColoredBox(color: Colors.transparent),
                ),
              ),
            ],
            Positioned(
              key: const ValueKey('stamp-settings-drawer'),
              top: 0,
              bottom: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !_panelOpen,
                child: ExcludeSemantics(
                  excluding: !_panelOpen,
                  child: AnimatedSlide(
                    offset: _panelOpen ? Offset.zero : const Offset(1, 0),
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    child: _buildPanel(context),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Portrait: viewfinder + bottom control bar. Landscape: viewfinder +
  /// right-hand control rail (spec §5).
  Widget _buildStage(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final landscape = constraints.maxWidth > constraints.maxHeight;
        if (landscape) {
          return Row(
            children: [
              Expanded(child: _buildLandscapeViewfinder()),
              _buildRail(),
            ],
          );
        }
        return Column(
          children: [
            Expanded(child: _buildPortraitViewfinder()),
            _buildBottomBar(),
          ],
        );
      },
    );
  }

  Widget _buildPortraitViewfinder() {
    // Aspect box, centered: never stretched, letterboxed by the black stage.
    return Center(
      child: AspectRatio(aspectRatio: 3 / 4, child: _buildPreviewStack()),
    );
  }

  Widget _buildLandscapeViewfinder() {
    return Padding(
      padding: const EdgeInsets.all(6),
      child: _buildPreviewStack(),
    );
  }

  Widget _buildPreviewStack() {
    final options = _stampOptions;
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildViewfinder(),
        // Live GPS card — same layout math as the burned-in painter.
        if (_captured == null)
          IgnorePointer(
            child: GpsStampOverlay(
              data: _stampData(),
              options: options,
              mapChild: options.enabled && options.showMap
                  ? _buildMiniMap()
                  : null,
            ),
          ),
        if (_capturing)
          Container(
            color: Colors.black54,
            alignment: Alignment.center,
            child: const CircularProgressIndicator(),
          ),
        if (_cameraError != null && _captured == null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Material(
              color: Colors.black54,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    const Icon(
                      Icons.error_outline,
                      size: 14,
                      color: Colors.amber,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _cameraError!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.amber,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildViewfinder() {
    final captured = _captured;
    if (captured != null) {
      // Contain, not cover: the preview must show the ENTIRE saved photo.
      return Image.memory(
        captured,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Container(
          color: const Color(0xFF101820),
          alignment: Alignment.center,
          child: const Text(
            'Could not display the photo',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ),
      );
    }
    if (_virtualOn) {
      return CameraVirtualPreview(
        key: _virtualPreview,
        source: widget.virtualCamera!,
        active: widget.visible && _foreground && !_capturing,
      );
    }
    final camera = _camera;
    if (camera != null && camera.value.isInitialized) {
      // CameraPreview wraps itself in an AspectRatio — never distorted.
      return ColoredBox(color: Colors.black, child: CameraPreview(camera));
    }
    return Container(
      color: const Color(0xFF101820),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.photo_camera_outlined,
            size: 36,
            color: Colors.white24,
          ),
          const SizedBox(height: 6),
          if (_session.loading)
            const Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
          Text(
            _inFlutterTest
                ? 'Camera preview (test placeholder)'
                : (_cameraError ??
                      (_session.loading
                          ? 'Starting camera…'
                          : 'Camera paused')),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
          if (!_inFlutterTest && !_session.loading && _cameraError != null)
            TextButton.icon(
              onPressed: _startCamera,
              icon: const Icon(Icons.refresh),
              label: const Text('Retry camera'),
            ),
        ],
      ),
    );
  }

  Widget _buildMiniMap() {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(color: Colors.blueGrey),
      child: _inFlutterTest
          ? Container(
              color: Colors.blueGrey.shade100,
              child: const Icon(Icons.map, size: 22, color: Colors.blueGrey),
            )
          : Stack(
              children: [
                Positioned.fill(
                  child: MapLibreMap(
                    styleString: MapService.styleUrl(_sim.mapStyle),
                    initialCameraPosition: CameraPosition(
                      target: LatLng(_lat, _lng),
                      // Wider overview (user request: the thumbnail was far
                      // too zoomed in at 15.5).
                      zoom: 12.5,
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
                ),
                // The stamp location pin: the camera targets (_lat, _lng)
                // at the exact center, so a centered pin marks it (user
                // request: the pin never showed on the snapshot).
                const Center(
                  child: Tooltip(
                    message: 'Stamp location',
                    child: Icon(
                      Icons.location_on,
                      size: 22,
                      color: Colors.redAccent,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  // --------------------------------------------------------------- controls

  Widget _roundButton(IconData icon, String tooltip, VoidCallback? onTap) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        icon: Icon(icon, color: Colors.white70),
        onPressed: onTap,
        color: Colors.white70,
      ),
    );
  }

  List<Widget> _leadingControls() => [
    if (!_virtualOn && _cameras.length > 1)
      _roundButton(
        Icons.cameraswitch,
        'Switch camera',
        _session.loading || _capturing ? null : _flipCamera,
      ),
    _roundButton(
      Icons.tune,
      'Stamp settings',
      () => setState(() => _panelOpen = !_panelOpen),
    ),
  ];

  Widget _captureControl() {
    if (_captured != null) {
      return Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton(onPressed: _retake, child: const Text('Retake')),
          if (_saveFailed) ...[
            const SizedBox(width: 8),
            FilledButton(
              onPressed: _saveToGallery,
              child: const Text('Retry save'),
            ),
          ],
        ],
      );
    }
    return Tooltip(
      message: 'Capture',
      child: SizedBox(
        width: 64,
        height: 64,
        child: FilledButton(
          onPressed:
              _capturing ||
                  (!_virtualOn && (_session.loading || _camera == null))
              ? null
              : _capture,
          style: FilledButton.styleFrom(
            padding: EdgeInsets.zero,
            shape: const CircleBorder(),
          ),
          child: _capturing
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.camera_alt),
        ),
      ),
    );
  }

  Widget _trailingControls() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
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
  );

  /// Save/failed status line shown under the preview after a capture.
  Widget? _captureStatus() {
    if (_captured == null) return null;
    final text = _saveFailed
        ? 'Photo captured — save failed, tap Retry save'
        : (_savedPath ?? 'Photo captured');
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          Icon(
            _saveFailed ? Icons.error_outline : Icons.check_circle,
            size: 14,
            color: _saveFailed ? Colors.amber : Colors.greenAccent,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    return Container(
      color: const Color(0xF0000000),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_captureStatus() != null) _captureStatus()!,
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: _captured != null
                ? Center(child: _captureControl())
                : Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: _leadingControls(),
                      ),
                      _captureControl(),
                      _trailingControls(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildRail() {
    return Container(
      width: 168,
      color: const Color(0xF0000000),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: _leadingControls(),
          ),
          const Spacer(),
          Center(child: _captureControl()),
          const Spacer(),
          _captureStatus() ?? const SizedBox.shrink(),
          FittedBox(fit: BoxFit.scaleDown, child: _trailingControls()),
        ],
      ),
    );
  }

  // ----------------------------------------------------------------- panel

  Widget _buildPanel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sim = _sim;
    final width = math.min(300.0, MediaQuery.sizeOf(context).width * 0.85);
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(left: BorderSide(color: scheme.outlineVariant)),
        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)],
      ),
      child: Material(
        color: scheme.surface,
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
                    '${_padded(_when.day)} '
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
                    '${_padded(_when.hour)}:${_padded(_when.minute)}',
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
                const Divider(height: 20),
                const Text(
                  'GPS stamp on photo',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'GPS stamp',
                    style: TextStyle(fontSize: 13),
                  ),
                  value: sim.stampEnabled,
                  onChanged: (value) {
                    sim.setStampEnabled(value);
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Map thumbnail',
                    style: TextStyle(fontSize: 13),
                  ),
                  value: sim.stampShowMap,
                  onChanged: (value) {
                    sim.setStampShowMap(value);
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Coordinates',
                    style: TextStyle(fontSize: 13),
                  ),
                  value: sim.stampShowCoords,
                  onChanged: (value) {
                    sim.setStampShowCoords(value);
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Address', style: TextStyle(fontSize: 13)),
                  value: sim.stampShowAddress,
                  onChanged: (value) {
                    sim.setStampShowAddress(value);
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Date & time',
                    style: TextStyle(fontSize: 13),
                  ),
                  value: sim.stampShowDateTime,
                  onChanged: (value) {
                    sim.setStampShowDateTime(value);
                    setState(() {});
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
