import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

const virtualCameraChannel = MethodChannel('com.relocation.app/virtual_camera');

enum CameraBackend { automatic, internal, lsposed, lspatch }

abstract interface class VirtualCameraBackend {
  bool get available;
  String get limitation;
}

class NativeCameraBackend implements VirtualCameraBackend {
  NativeCameraBackend(this.capabilities);
  final Map<String, dynamic> capabilities;
  @override
  bool get available => capabilities['nativeSessionActive'] == true;
  @override
  String get limitation =>
      capabilities['nativeFallbackReason'] as String? ??
      'Native virtual-camera access is unavailable. Using internal simulation.';
}

class InternalCameraBackend implements VirtualCameraBackend {
  @override
  bool get available => true;
  @override
  String get limitation => 'Internal simulation only';
}

class LsposedCameraBackend implements VirtualCameraBackend {
  @override
  bool get available => false;
  @override
  String get limitation =>
      'LSPosed Module Not Active — target-process integration not installed';
}

class LspatchCameraBackend implements VirtualCameraBackend {
  @override
  bool get available => false;
  @override
  String get limitation =>
      'LSPatch Setup Required — app-specific APK injection, no universal override';
}

class VirtualCameraController extends ChangeNotifier {
  Map<String, dynamic>? media;
  Map<String, dynamic> diagnostics = {};
  bool enabled = false, busy = false, loop = true, mirror = false;
  int rotation = 0;
  CameraBackend backend = CameraBackend.automatic;
  String? error, lastCapture, lastTest;
  bool _closed = false;
  VirtualCameraBackend get implementation => switch (backend) {
    CameraBackend.lsposed => LsposedCameraBackend(),
    CameraBackend.lspatch => LspatchCameraBackend(),
    CameraBackend.automatic =>
      nativeBackend.available ? nativeBackend : InternalCameraBackend(),
    _ => InternalCameraBackend(),
  };
  NativeCameraBackend get nativeBackend => NativeCameraBackend(diagnostics);
  bool get nativeActive =>
      backend == CameraBackend.automatic && nativeBackend.available;
  String get nativeFallbackReason => nativeBackend.limitation;
  bool get ready =>
      enabled && media != null && implementation.available && error == null;
  String get status {
    if (!enabled) return 'Virtual Camera Disabled';
    if (!implementation.available) return implementation.limitation;
    if (media == null) return 'Selected Media Invalid';
    if (error != null) return 'Camera Replacement Failed';
    return nativeActive
        ? 'Virtual Camera Active — authorized virtual-device context'
        : 'Virtual Camera Ready — internal simulation';
  }

  void changed() {
    if (!_closed) notifyListeners();
  }

  Future<void> load() async {
    await run(() async {
      final prefs = await SharedPreferences.getInstance();
      enabled = prefs.getBool('vc.enabled') ?? false;
      loop = prefs.getBool('vc.loop') ?? true;
      mirror = prefs.getBool('vc.mirror') ?? false;
      rotation = prefs.getInt('vc.rotation') ?? 0;
      final storedMethod = prefs.getString('vc.backend');
      backend = CameraBackend.values.firstWhere(
        (value) => value.name == storedMethod,
        orElse: () => CameraBackend.automatic,
      );
      if (!implementation.available) {
        backend = CameraBackend.internal;
        await prefs.setString('vc.backend', backend.name);
      }
      await _refreshCapabilities();
      media = await virtualCameraChannel.invokeMapMethod<String, dynamic>(
        'restore',
      );
    });
  }

  Future<void> _refreshCapabilities() async {
    diagnostics =
        await virtualCameraChannel.invokeMapMethod<String, dynamic>(
          'capabilities',
        ) ??
        {};
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('vc.enabled', enabled);
    await prefs.setBool('vc.loop', loop);
    await prefs.setBool('vc.mirror', mirror);
    await prefs.setInt('vc.rotation', rotation);
    await prefs.setString('vc.backend', backend.name);
  }

  Future<void> configure({
    bool? on,
    bool? looping,
    bool? mirrored,
    int? degrees,
    CameraBackend? method,
  }) async {
    if (busy) return;
    enabled = on ?? enabled;
    loop = looping ?? loop;
    mirror = mirrored ?? mirror;
    rotation = degrees ?? rotation;
    backend = method ?? backend;
    error = null;
    changed();
    await run(() async {
      await save();
      if (enabled && backend == CameraBackend.automatic) {
        await _refreshCapabilities();
      }
    });
  }

  Future<void> select(bool video) => run(() async {
    final picked = await virtualCameraChannel.invokeMapMethod<String, dynamic>(
      'select',
      {'video': video},
    );
    if (picked != null) {
      media = picked;
      lastCapture = null;
    }
  });
  Future<void> remove() => run(() async {
    await virtualCameraChannel.invokeMethod<void>('remove');
    media = null;
    enabled = false;
    lastCapture = null;
    await save();
  });
  Future<void> capture(int positionMs, {int? captureTimeMs}) {
    final eventTime = captureTimeMs ?? DateTime.now().millisecondsSinceEpoch;
    return run(() async {
      if (!ready) {
        throw StateError(
          'Enable internal simulation and select valid media first',
        );
      }
      lastCapture = await virtualCameraChannel.invokeMethod<String>('capture', {
        'positionMs': positionMs,
        'captureTimeMs': eventTime,
        'rotation': rotation,
        'mirror': mirror,
      });
      lastTest = DateTime.fromMillisecondsSinceEpoch(eventTime)
          .toLocal()
          .toIso8601String();
    });
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    busy = true;
    error = null;
    changed();
    try {
      await action();
    } on PlatformException catch (e) {
      error = e.message ?? 'Media operation failed';
    } on MissingPluginException {
      error = 'Android backend unavailable';
    } catch (_) {
      error = 'Operation failed. Re-select the media and retry.';
    } finally {
      busy = false;
      changed();
    }
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
