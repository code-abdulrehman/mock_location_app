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
  LsposedCameraBackend([this.capabilities = const {}]);
  final Map<String, dynamic> capabilities;
  @override
  bool get available => capabilities['hookFrameworkActive'] == true;
  @override
  String get limitation =>
      'Relocation module not active — enable it in the guest framework and scope selected Camera1 targets';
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
  bool camera2 = false;
  int rotation = 0;
  CameraBackend backend = CameraBackend.automatic;
  String? error, lastCapture, lastTest;
  bool _closed = false, _refreshing = false;
  VirtualCameraBackend get implementation => switch (backend) {
    CameraBackend.lsposed => LsposedCameraBackend(diagnostics),
    CameraBackend.lspatch => LspatchCameraBackend(),
    CameraBackend.automatic =>
      nativeBackend.available
          ? nativeBackend
          : (hookBackend.available ? hookBackend : InternalCameraBackend()),
    _ => InternalCameraBackend(),
  };
  LsposedCameraBackend get hookBackend => LsposedCameraBackend(diagnostics);
  bool get hookSelected =>
      backend == CameraBackend.lsposed ||
      (backend == CameraBackend.automatic &&
          !nativeBackend.available &&
          hookBackend.available);
  bool get hookActive =>
      ready && hookSelected && diagnostics['hookFeedActive'] == true;
  NativeCameraBackend get nativeBackend => NativeCameraBackend(diagnostics);
  bool get nativeActive =>
      ready && backend == CameraBackend.automatic && nativeBackend.available;
  String get nativeFallbackReason => nativeBackend.limitation;
  String get methodLabel => switch (backend) {
    CameraBackend.automatic => 'Automatic detection',
    CameraBackend.internal => 'Internal simulation',
    CameraBackend.lsposed => 'Relocation module',
    CameraBackend.lspatch => 'LSPatch',
  };
  String get backendExplanation {
    if (hookSelected && hookBackend.available) {
      if (camera2) {
        return 'Relocation module detected. Camera1 remains available. Experimental Android 9 Camera2 preview/JPEG/YUV paths are enabled for selected targets; CameraX depends on its output path. Reopen targets after changing this setting. Protected/private buffers, RAW and recording are unsupported.';
      }
      return 'Detected Relocation Camera1 module. Only scoped Camera1 targets can receive this source. Selecting an app here also requires enabling its scope in LSPosed. Camera2/CameraX are unsupported.';
    }
    if (backend == CameraBackend.lsposed) return hookBackend.limitation;
    if (backend == CameraBackend.automatic) {
      return nativeBackend.available
          ? 'Native session is available inside an authorized virtual device. This does not replace cameras in ordinary phone apps.'
          : '$nativeFallbackReason Other apps keep their real camera. Internal simulation works in Relocation’s Cam tab.';
    }
    return 'Internal preview and capture in Relocation’s Cam tab. Other apps keep their real camera.';
  }

  bool get ready =>
      enabled && media != null && implementation.available && error == null;
  String get status {
    if (!enabled) return 'Virtual Camera Disabled';
    if (!implementation.available) return implementation.limitation;
    if (media == null) return 'Selected Media Invalid';
    if (error != null) return 'Camera Replacement Failed';
    if (hookSelected && hookBackend.available) {
      return hookActive
          ? (diagnostics['hookCamera2FeedActive'] == true
                ? 'Virtual Camera Active — experimental Camera2 path'
                : 'Virtual Camera Active — Relocation Camera1 module')
          : (diagnostics['hookInternalFeedActive'] == true
                ? 'Module test active in Relocation — no external feed confirmed'
                : (camera2
                      ? 'Virtual Camera Ready — waiting for a scoped compatible target'
                      : 'Virtual Camera Ready — waiting for a scoped Camera1 target'));
    }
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
      camera2 = prefs.getBool('vc.camera2') ?? false;
      rotation = prefs.getInt('vc.rotation') ?? 0;
      final storedMethod = prefs.getString('vc.backend');
      backend = CameraBackend.values.firstWhere(
        (value) => value.name == storedMethod,
        orElse: () => CameraBackend.automatic,
      );
      if (backend == CameraBackend.lspatch) {
        backend = CameraBackend.internal;
        await prefs.setString('vc.backend', backend.name);
      }
      await _syncHook();
      await _refreshCapabilities();
      media = await virtualCameraChannel.invokeMapMethod<String, dynamic>(
        'restore',
      );
    });
  }

  Future<void> refreshDiagnostics() async {
    if (busy || _refreshing) return;
    _refreshing = true;
    try {
      await _refreshCapabilities();
    } catch (_) {
      diagnostics = {
        ...diagnostics,
        'Runtime check error':
            'Camera diagnostics unavailable; retry in this Android instance.',
      };
    } finally {
      // A diagnostics check must never clear an existing media/capture failure
      // or turn a previously invalid source into a ready camera feed.
      _refreshing = false;
      changed();
    }
  }

  Future<void> _syncHook() async {
    await virtualCameraChannel.invokeMethod<dynamic>('configureHook', {
      'enabled':
          enabled &&
          backend != CameraBackend.internal &&
          backend != CameraBackend.lspatch,
      'loop': loop,
      'mirror': mirror,
      'rotation': rotation,
      'camera2': camera2,
    });
    final prefs = await SharedPreferences.getInstance();
    await virtualCameraChannel.invokeMethod<dynamic>('setHookTargets', {
      'packages': prefs.getStringList('vc.targets') ?? <String>[],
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
    await prefs.setBool('vc.camera2', camera2);
    await prefs.setInt('vc.rotation', rotation);
    await prefs.setString('vc.backend', backend.name);
  }

  Future<void> configure({
    bool? on,
    bool? looping,
    bool? mirrored,
    bool? camera2Compatibility,
    int? degrees,
    CameraBackend? method,
  }) async {
    if (busy) return;
    enabled = on ?? enabled;
    loop = looping ?? loop;
    mirror = mirrored ?? mirror;
    camera2 = camera2Compatibility ?? camera2;
    rotation = degrees ?? rotation;
    backend = method ?? backend;
    error = null;
    changed();
    await run(() async {
      await save();
      await _syncHook();
      if (enabled &&
          (backend == CameraBackend.automatic ||
              backend == CameraBackend.lsposed)) {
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
    await _syncHook();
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
