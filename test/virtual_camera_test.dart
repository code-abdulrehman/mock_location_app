import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:relocation/feature/virtualcamera/virtual_camera_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Map<String, dynamic>? source;
  bool fail = false;
  final calls = <MethodCall>[];
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    source = null;
    fail = false;
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(virtualCameraChannel, (call) async {
          calls.add(call);
          if (fail) {
            throw PlatformException(
              code: 'MEDIA_ERROR',
              message: 'Invalid media',
            );
          }
          return switch (call.method) {
            'restore' || 'select' => source,
            'capabilities' => {
              'externalAvailable': false,
              'root': 'Not verified',
            },
            'capture' => 'content://media/external/images/media/100',
            _ => null,
          };
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(virtualCameraChannel, null),
  );
  test('restores selection and persistent enable/options', () async {
    source = {'path': '/private/source', 'video': false};
    final first = VirtualCameraController();
    await first.load();
    await first.configure(
      on: true,
      mirrored: true,
      degrees: 90,
      looping: false,
    );
    final second = VirtualCameraController();
    await second.load();
    expect(second.ready, true);
    expect(second.mirror, true);
    expect(second.rotation, 90);
    expect(second.loop, false);
    first.dispose();
    second.dispose();
  });
  test('missing media never reports ready or active', () async {
    final c = VirtualCameraController();
    await c.load();
    await c.configure(on: true);
    expect(c.ready, false);
    expect(c.status, 'Selected Media Invalid');
    c.dispose();
  });
  test('unavailable LSPosed and LSPatch never activate', () async {
    source = {'path': '/private/source', 'video': false};
    final c = VirtualCameraController();
    await c.load();
    for (final backend in [CameraBackend.lsposed, CameraBackend.lspatch]) {
      await c.configure(on: true, method: backend);
      expect(c.ready, false);
      expect(c.status.startsWith('Virtual Camera Active'), false);
    }
    c.dispose();
  });
  test(
    'video capture sends playback position and transform; off blocks capture',
    () async {
      source = {'path': '/private/video', 'video': true};
      final c = VirtualCameraController();
      await c.load();
      await c.configure(on: true, degrees: 270, mirrored: true);
      await c.capture(2530, captureTimeMs: 1792143342000);
      final capture = calls.lastWhere((call) => call.method == 'capture');
      expect(capture.arguments, {
        'positionMs': 2530,
        'captureTimeMs': 1792143342000,
        'rotation': 270,
        'mirror': true,
      });
      expect(c.lastCapture, isNotNull);
      await c.configure(on: false);
      calls.clear();
      await c.capture(0);
      expect(calls.where((call) => call.method == 'capture'), isEmpty);
      c.dispose();
    },
  );
  test(
    'picker cancellation preserves selection; remove disables and clears',
    () async {
      source = {'path': '/private/image', 'video': false};
      final c = VirtualCameraController();
      await c.load();
      source = null;
      await c.select(true);
      expect(c.media?['path'], '/private/image');
      await c.remove();
      expect(c.media, null);
      expect(c.enabled, false);
      c.dispose();
    },
  );
  test('backend error is recoverable and busy resets', () async {
    final c = VirtualCameraController();
    await c.load();
    fail = true;
    await c.select(false);
    expect(c.error, 'Invalid media');
    expect(c.busy, false);
    fail = false;
    source = {'path': '/private/valid', 'video': false};
    await c.select(false);
    expect(c.error, null);
    expect(c.media, isNotNull);
    c.dispose();
  });
  test(
    'previous unsupported backend restores to internal simulation',
    () async {
      SharedPreferences.setMockInitialValues({
        'vc.backend': 'lspatch',
        'vc.enabled': true,
      });
      source = {'path': '/private/image', 'video': false};
      final c = VirtualCameraController();
      await c.load();
      expect(c.backend, CameraBackend.internal);
      expect(c.ready, true);
      expect(c.status.contains('Setup Required'), false);
      c.dispose();
    },
  );
  test('native support hints alone cannot activate a feed; automatic rechecks native access', () async {
    source = {'path': '/private/image', 'video': false};
    final c = VirtualCameraController();
    await c.load();
    c.diagnostics = {
      'nativeHardwareSupport': true,
      'nativeCreationApiAvailable': true,
    };
    expect(c.nativeActive, false);
    calls.clear();
    await c.configure(on: true, method: CameraBackend.automatic);
    expect(calls.any((call) => call.method == 'capabilities'), true);
    expect(c.ready, true);
    expect(c.status, contains('internal simulation'));
    expect(c.nativeActive, false);
    c.dispose();
  });
}
