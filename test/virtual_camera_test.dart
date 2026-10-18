import 'dart:async';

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
  test('guest diagnostics refresh preserves media and never activates external replacement', () async {
    source = {'path': '/private/image', 'video': false};
    final c = VirtualCameraController();
    await c.load();
    await c.configure(on: true);
    final selected = c.media;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          virtualCameraChannel,
          (call) async => {
            'Runtime API': 28,
            'runtimeCameraChecked': true,
            'runtimeCameraCount': 0,
            'externalAvailable': false,
            'nativeSessionActive': false,
            'nativeFallbackReason': 'Android 9 guest uses internal simulation.',
          },
        );
    await c.refreshDiagnostics();
    expect(c.diagnostics['Runtime API'], 28);
    expect(c.diagnostics['runtimeCameraCount'], 0);
    expect(c.media, same(selected));
    expect(c.enabled, true);
    expect(c.ready, true);
    expect(c.nativeActive, false);
    expect(c.status, contains('internal simulation'));
    c.dispose();
  });
  test('diagnostics refresh preserves media errors and recovers its own query failures', () async {
    source = {'path': '/private/image', 'video': false};
    final c = VirtualCameraController();
    await c.load();
    await c.configure(on: true);
    c.error = 'Video decoding failed';
    fail = true;
    await c.refreshDiagnostics();
    expect(c.busy, false);
    expect(c.error, 'Video decoding failed');
    expect(c.ready, false);
    expect(c.diagnostics['Runtime check error'], isNotNull);
    fail = false;
    await c.refreshDiagnostics();
    expect(c.diagnostics.containsKey('Runtime check error'), false);
    expect(c.error, 'Video decoding failed');
    expect(c.ready, false);
    c.dispose();
  });
  test('embedded module needs a framework handshake and recent feed before reporting Active', () async {
    source = {'path': '/private/image', 'video': false};
    final c = VirtualCameraController();
    await c.load();
    await c.configure(on: true, method: CameraBackend.lsposed);
    expect(c.ready, false);
    c.diagnostics = {'hookFrameworkActive': true, 'hookFeedActive': false};
    expect(c.ready, true);
    expect(c.hookActive, false);
    expect(c.status, contains('waiting'));
    c.diagnostics['hookFeedActive'] = true;
    expect(c.status, 'Virtual Camera Active — Relocation Camera1 module');
    await c.configure(on: false);
    final config = calls.lastWhere((call) => call.method == 'configureHook');
    expect(config.arguments['enabled'], false);
    expect(c.status, 'Virtual Camera Disabled');
    c.dispose();
  });
  test('automatic label stays automatic when a module is detected', () async {
    source = {'path': '/private/image', 'video': false};
    final c = VirtualCameraController();
    await c.load();
    c.enabled = true;
    c.diagnostics = {'hookFrameworkActive': true, 'hookFeedActive': false};
    expect(c.methodLabel, 'Automatic detection');
    expect(c.hookSelected, true);
    expect(c.status, contains('waiting'));
    expect(c.backendExplanation, contains('Camera2/CameraX are unsupported'));
    c.diagnostics['hookInternalFeedActive'] = true;
    expect(c.status, contains('no external feed confirmed'));
    expect(c.hookActive, false);
    c.diagnostics['hookFeedActive'] = true;
    expect(c.hookActive, true);
    c.error = 'Selected media failed';
    expect(c.hookActive, false);
    c.dispose();
  });

  test(
    'native session is never reported active when off, missing or invalid',
    () {
      final c = VirtualCameraController();
      c.diagnostics = {'nativeSessionActive': true};
      c.media = {'path': '/private/image', 'video': false};
      expect(c.nativeActive, false);
      c.enabled = true;
      expect(c.nativeActive, true);
      c.error = 'Decode failed';
      expect(c.nativeActive, false);
      c.error = null;
      c.media = null;
      expect(c.nativeActive, false);
      expect(c.status, 'Selected Media Invalid');
      c.dispose();
    },
  );
  test('Camera2 opt-in persists independently and synchronizes native scope settings', () async {
    final first = VirtualCameraController();
    await first.load();
    expect(first.camera2, false);
    await first.configure(camera2Compatibility: true);
    expect(first.enabled, false);
    final sync = calls.lastWhere((call) => call.method == 'configureHook');
    expect((sync.arguments as Map)['camera2'], true);
    expect((sync.arguments as Map)['enabled'], false);
    final restored = VirtualCameraController();
    await restored.load();
    expect(restored.camera2, true);
    expect(restored.enabled, false);
    await restored.configure(camera2Compatibility: false);
    expect(
      (await SharedPreferences.getInstance()).getBool('vc.camera2'),
      false,
    );
    first.dispose();
    restored.dispose();
  });
  test('Camera2 opt-in alone cannot claim active replacement', () async {
    final c = VirtualCameraController()
      ..media = {'path': '/private/source', 'video': false}
      ..enabled = true
      ..camera2 = true
      ..diagnostics = {'hookFrameworkActive': true, 'hookCamera2Enabled': true};
    expect(c.status, contains('waiting for a scoped compatible target'));
    expect(c.status, isNot(contains('Virtual Camera Active')));
    c.diagnostics = {
      'hookFrameworkActive': true,
      'hookFeedActive': true,
      'hookCamera2FeedActive': true,
    };
    expect(c.status, 'Virtual Camera Active — experimental Camera2 path');
    c.enabled = false;
    expect(c.status, 'Virtual Camera Disabled');
    c.dispose();
  });
  test('background diagnostics do not disable media controls or duplicate requests', () async {
    source = {'path': '/private/image', 'video': false};
    final c = VirtualCameraController();
    await c.load();
    final pending = Completer<Map<String, dynamic>>();
    var count = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(virtualCameraChannel, (call) async {
          if (call.method == 'capabilities') {
            count++;
            return pending.future;
          }
          return null;
        });
    final check = c.refreshDiagnostics();
    await Future<void>.delayed(Duration.zero);
    expect(c.busy, false);
    await c.refreshDiagnostics();
    expect(count, 1);
    pending.complete({'hookFrameworkActive': true});
    await check;
    expect(c.busy, false);
    expect(c.diagnostics['hookFrameworkActive'], true);
    c.dispose();
  });
}
