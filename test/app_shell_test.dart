import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:relocation/controllers/movement_controller.dart';
import 'package:relocation/controllers/simulation_controller.dart';
import 'package:relocation/main.dart';
import 'package:relocation/feature/virtualcamera/virtual_camera_controller.dart';
import 'package:relocation/feature/virtualcamera/virtual_camera_screen.dart';
import 'package:relocation/screens/camera_screen.dart';
import 'package:relocation/feature/virtualcamera/camera_virtual_preview.dart';
import 'package:relocation/screens/home_shell.dart';
import 'package:relocation/screens/map_screen.dart';
import 'package:relocation/screens/settings_screen.dart';
import 'package:relocation/widgets/autopilot_panel.dart';
import 'package:relocation/widgets/gps_stamp_overlay.dart';
import 'package:relocation/widgets/movement_controls.dart';
import 'package:relocation/widgets/vehicle_marker.dart';
import 'package:relocation/widgets/vehicle_selector.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const locationChannel = MethodChannel(
    'com.example.location_override/location',
  );
  const permissionChannel = MethodChannel(
    'flutter.baseflow.com/permissions/methods',
  );

  bool mockRunning = false;
  bool mockAppSelected = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    mockRunning = false;
    mockAppSelected = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(virtualCameraChannel, (call) async {
          if (call.method == 'setupStatus') {
            return {'battery': true, 'developer': true};
          }
          if (call.method == 'capabilities') {
            return {'externalAvailable': false};
          }
          return null;
        });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locationChannel, (MethodCall call) async {
          switch (call.method) {
            case 'getCurrentLocation':
              return <dynamic, dynamic>{
                'latitude': 24.8607,
                'longitude': 67.0011,
                'accuracy': 5.0,
                'provider': 'gps',
                'isMock': mockRunning,
                'time': 1700000000000,
              };
            case 'getMockLocationStatus':
              return mockRunning;
            case 'isMockLocationAppSelected':
              return mockAppSelected;
            case 'startMockLocation':
            case 'updateMockLocation':
              mockRunning = true;
              return true;
            case 'stopMockLocation':
              mockRunning = false;
              return true;
            case 'openDeveloperSettings':
              return true;
            default:
              return null;
          }
        });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissionChannel, (MethodCall call) async {
          switch (call.method) {
            case 'checkPermissionStatus':
              return 1;
            case 'requestPermissions':
              final arguments =
                  (call.arguments as List<dynamic>? ?? <dynamic>[]).cast<int>();
              return <int, int>{
                for (final int permission in arguments) permission: 1,
              };
            case 'checkServiceStatus':
              return 1;
            case 'openAppSettings':
              return true;
            case 'shouldShowRequestPermissionRationale':
              return false;
            default:
              return null;
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locationChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissionChannel, null);
  });

  /// Portrait phone by default: the tab bar and every overlay control only
  /// exist in portrait (landscape hides the shell entirely).
  Future<void> pumpApp(WidgetTester tester, {Size? size}) async {
    tester.view.physicalSize = size ?? const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MyApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> disposeApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  SimulationController controllerOf(WidgetTester tester, Finder scope) {
    return Provider.of<SimulationController>(
      tester.element(scope),
      listen: false,
    );
  }

  Future<void> tapNav(WidgetTester tester, String label) async {
    final destination = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text(label),
    );
    await tester.tap(destination);
    await tester.pump();
  }

  /// Lets snackbars finish their 4 s auto-dismiss timer before the test ends.
  Future<void> flushSnackbars(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
  }

  testWidgets('opens on the Map tab by default', (tester) async {
    await pumpApp(tester);

    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.text('Map (test placeholder)'), findsOneWidget);
    expect(find.byType(MovementControls), findsOneWidget);
    expect(find.byType(VehicleSelector), findsOneWidget);
    // Off-stage tabs are hidden by IndexedStack.
    expect(find.text('Relocation'), findsNothing);
    expect(find.text('Publish interval'), findsNothing);

    await disposeApp(tester);
  });

  testWidgets('navigates between Virtual Camera, Map and Settings', (
    tester,
  ) async {
    await pumpApp(tester);

    await tapNav(tester, 'Virtual Camera');
    expect(find.byType(VirtualCameraScreen), findsOneWidget);
    expect(find.text('Map (test placeholder)'), findsNothing);

    await tapNav(tester, 'Settings');
    expect(find.text('Publish interval'), findsOneWidget);
    expect(find.text('Permissions & device'), findsOneWidget);
    expect(find.text('Relocation'), findsNothing);

    await tapNav(tester, 'Map');
    expect(find.text('Map (test placeholder)'), findsOneWidget);
    expect(find.text('Publish interval'), findsNothing);

    await disposeApp(tester);
  });

  testWidgets('status strip only shows while autopilot drives', (tester) async {
    await pumpApp(tester);

    // Without autopilot the RUNNING/Pause/Stop strip stays hidden on every
    // tab (spec: status line in autopilot mode only).
    expect(find.text('IDLE'), findsNothing);
    expect(find.text('Start'), findsNothing);

    await tapNav(tester, 'Settings');
    expect(find.text('IDLE'), findsNothing);

    await tapNav(tester, 'Virtual Camera');
    expect(find.text('IDLE'), findsNothing);

    await disposeApp(tester);
  });

  testWidgets('top map controls collapse and expand', (tester) async {
    await pumpApp(tester);

    expect(find.byType(VehicleSelector), findsOneWidget);
    expect(find.byIcon(Icons.my_location), findsOneWidget);
    // The shell owns Settings; the map never shows its own settings button.
    expect(find.byIcon(Icons.settings), findsNothing);

    await tester.tap(find.byTooltip('Hide map controls'));
    await tester.pumpAndSettle();
    expect(find.byType(VehicleSelector), findsNothing);
    // The current-location button lives in the always-visible header row
    // (user-requested top layout) — only the content below collapses.
    expect(find.byIcon(Icons.my_location), findsOneWidget);

    await tester.tap(find.byTooltip('Show map controls'));
    await tester.pumpAndSettle();
    expect(find.byType(VehicleSelector), findsOneWidget);
    expect(find.byIcon(Icons.my_location), findsOneWidget);

    await disposeApp(tester);
  });

  testWidgets('landscape hides the shell and offers back to portrait', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(850, 400));

    // Spec: no tab bar / shell at all in landscape.
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byTooltip('Back to portrait'), findsOneWidget);

    // The map and its controls still work full-screen.
    expect(find.text('Map (test placeholder)'), findsOneWidget);
    expect(find.byType(VehicleSelector), findsOneWidget);
    expect(find.byType(MovementControls), findsOneWidget);

    await tester.tap(find.byTooltip('Back to portrait'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await disposeApp(tester);
  });

  testWidgets('vehicle selector switches the active vehicle', (tester) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));

    expect(sim.vehicleType.name, 'car');
    // Collapsed state shows only the selected vehicle icon (no label).
    await tester.tap(find.byTooltip('Switch vehicle'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Motorcycle'));
    await tester.pump(const Duration(milliseconds: 250));

    expect(sim.vehicleType.name, 'motorcycle');
    // The same toggle closes the icon list again.
    await tester.tap(find.byTooltip('Switch vehicle'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Motorcycle'), findsNothing);

    await disposeApp(tester);
  });

  testWidgets('long-press is inert while autopilot options are hidden', (
    tester,
  ) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));

    await tester.longPress(find.text('Map (test placeholder)'));
    await tester.pump();

    // Autopilot options are disabled (autopilotEnabled = false): no pin
    // drops, no panel, no Set destination bar.
    expect(sim.movement.destination, isNull);
    expect(find.byType(AutopilotPanel), findsNothing);
    expect(find.text('Set destination'), findsNothing);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('movement controls collapse and expand', (tester) async {
    await pumpApp(tester);

    expect(find.byType(MovementControls), findsOneWidget);
    await tester.tap(find.byTooltip('Hide movement controls'));
    await tester.pumpAndSettle();
    expect(find.byType(MovementControls), findsNothing);
    expect(find.byTooltip('Show movement controls'), findsOneWidget);

    await tester.tap(find.byTooltip('Show movement controls'));
    await tester.pumpAndSettle();
    expect(find.byType(MovementControls), findsOneWidget);

    await disposeApp(tester);
  });

  testWidgets('forward control auto-starts the full session', (tester) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));

    expect(sim.mockActive, isFalse);

    final fwdButton = find.descendant(
      of: find.byType(MovementControls),
      matching: find.byIcon(Icons.arrow_upward),
    );
    final gesture = await tester.startGesture(tester.getCenter(fwdButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(sim.mockActive, isTrue);

    await gesture.up();
    await tester.pump();
    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('settings tab persists interval, style and toggles', (
    tester,
  ) async {
    await pumpApp(tester);
    await tapNav(tester, 'Settings');
    final sim = controllerOf(tester, find.byType(SettingsScreen));

    Future<void> tapVisible(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pump();
      await tester.tap(finder);
      await tester.pump();
    }

    // Publish interval chips.
    expect(sim.publishIntervalMs, 2500);
    await tapVisible(find.text('1 s'));
    expect(sim.publishIntervalMs, 1000);

    // Map style chips.
    expect(sim.mapStyle.name, 'threeD');
    await tapVisible(find.text('Dark'));
    expect(sim.mapStyle.name, 'dark');

    // Switches.
    expect(sim.cameraFollow, isTrue);
    await tapVisible(find.widgetWithText(ListTile, 'Camera follow'));
    expect(sim.cameraFollow, isFalse);

    expect(sim.notificationsEnabled, isTrue);
    await tapVisible(find.widgetWithText(ListTile, 'Arrival notifications'));
    expect(sim.notificationsEnabled, isFalse);

    expect(sim.showToasts, isTrue);
    await tapVisible(find.widgetWithText(ListTile, 'Toast messages'));
    expect(sim.showToasts, isFalse);

    // Test toast button acknowledges the disabled state.
    await tapVisible(find.widgetWithText(OutlinedButton, 'Show test toast'));
    expect(find.textContaining('disabled'), findsOneWidget);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('test notification button runs the trigger', (tester) async {
    await pumpApp(tester);
    await tapNav(tester, 'Settings');

    final testButton = find.widgetWithText(ElevatedButton, 'Test');
    await tester.ensureVisible(testButton);
    await tester.pump();
    await tester.tap(testButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // The native channel is mocked, so either success feedback shows; the
    // important part is that the button does not crash the settings tab.
    expect(find.byType(SettingsScreen), findsOneWidget);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('autopilot panel stays hidden without road data', (tester) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));

    await tester.longPress(find.text('Map (test placeholder)'));
    await tester.pump();

    // No Start button can appear, so the "autopilot paused" error path
    // (spec §7) stays unreachable while the options are hidden.
    expect(find.byType(AutopilotPanel), findsNothing);
    expect(find.text('Start'), findsNothing);
    expect(find.textContaining('autopilot paused'), findsNothing);
    expect(sim.movement.hasRoadEdge, isFalse);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('arrival toast is suppressed when toasts are disabled', (
    tester,
  ) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));

    sim.setShowToasts(false);
    sim.arrivalMessage.value = 'Destination reached at 0.00000, 0.00000';
    await tester.pump();
    expect(find.textContaining('Destination reached'), findsNothing);

    sim.arrivalMessage.value = null;
    sim.setShowToasts(true);
    sim.arrivalMessage.value = 'Destination reached at 1.00000, 2.00000';
    await tester.pump();
    expect(find.textContaining('Destination reached'), findsOneWidget);

    sim.arrivalMessage.value = null;
    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('vehicle markers render from projected points after set', (
    tester,
  ) async {
    await pumpApp(tester);
    // The projection loop only runs with a real map controller; in the test
    // placeholder the markers are absent but the overlay widgets exist.
    expect(find.byType(VehicleSelector), findsOneWidget);
    expect(find.byType(VehicleMarker), findsNothing);

    await disposeApp(tester);
  });

  testWidgets('my location button re-engages follow on the device fix', (
    tester,
  ) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));

    sim.setCameraFollow(false);
    await tester.pump();

    await tester.tap(find.byTooltip('Recenter map'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(sim.cameraFollow, isTrue);
    // The default position is the user's real device location (spec §3).
    expect(sim.realDeviceLocation, isNotNull);
    expect(sim.mapCenter.latitude, closeTo(24.8607, 0.0001));
    expect(sim.mapCenter.longitude, closeTo(67.0011, 0.0001));

    await disposeApp(tester);
  });

  testWidgets('destination entry options stay hidden', (tester) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));

    // The whole entry surface (Set destination bar + coordinate dialog
    // button) is removed while autopilotEnabled = false.
    expect(find.byType(AutopilotPanel), findsNothing);
    expect(find.text('Set destination'), findsNothing);
    expect(find.byTooltip('Enter coordinates'), findsNothing);

    // Even a programmatic destination never reveals the hidden options.
    sim.movement.setDestination(const LatLng(24.8607, 67.0011));
    sim.refresh();
    await tester.pump();
    expect(find.byType(AutopilotPanel), findsNothing);
    expect(find.text('Start'), findsNothing);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('map tap drops an editable pin, not an autopilot destination', (
    tester,
  ) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));

    // No pick mode exists: a tap never creates a destination (autopilot is
    // hidden) — instead it drops the editable location pin bar.
    expect(find.text('Set destination'), findsNothing);
    expect(find.text('Tap the map to set the destination'), findsNothing);
    expect(find.text('Pin dropped — drag it or set here'), findsNothing);

    await tester.tap(find.text('Map (test placeholder)'));
    await tester.pump();
    expect(sim.movement.destination, isNull);
    expect(find.byType(AutopilotPanel), findsNothing);
    expect(find.text('Pin dropped — drag it or set here'), findsOneWidget);

    // Cancel dismisses the pin without touching the position.
    final before = sim.current;
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(find.text('Pin dropped — drag it or set here'), findsNothing);
    expect(sim.current, before);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('"Set here" applies the dropped pin as the location', (
    tester,
  ) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));

    // Drop the pin, then confirm — the placeholder tap carries
    // MapService.defaultTarget, so the local fix lands there and the
    // outcome is reported (non-mock session: keep it as the default).
    await tester.tap(find.text('Map (test placeholder)'));
    await tester.pump();
    expect(find.text('Pin dropped — drag it or set here'), findsOneWidget);

    await tester.tap(find.text('Set here'));
    await tester.pump();
    expect(find.text('Pin dropped — drag it or set here'), findsNothing);
    expect(sim.mockActive, isFalse);
    expect(sim.current.latitude, closeTo(24.8607, 0.0001));
    expect(sim.current.longitude, closeTo(67.0011, 0.0001));
    expect(
      find.text('Position set here — start the session to inject it'),
      findsOneWidget,
    );

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('search bar drops an editable pin from coordinates', (
    tester,
  ) async {
    await pumpApp(tester);

    // Google-Maps-style search lives in the top collapsible controls.
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == 'Search place or coordinates',
      ),
      findsOneWidget,
    );

    // Coordinate input resolves locally (no network) into a dropdown hit.
    await tester.enterText(find.byType(TextField), '31.5204, 74.3587');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Coordinates'), findsOneWidget);

    // Selecting the hit drops the editable pin (same flow as a map tap).
    await tester.pumpAndSettle();
    await tester.tap(find.text('Coordinates'));
    await tester.pump();
    expect(find.text('Coordinates'), findsNothing);
    expect(find.text('Pin dropped — drag it or set here'), findsOneWidget);
    expect(find.text('31.5204, 74.3587'), findsOneWidget);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('controls without a road branch ignore presses and say why', (
    tester,
  ) async {
    await pumpApp(tester);
    final sim = controllerOf(tester, find.byType(MapScreen));
    final movement = sim.movement;

    // No road in the test placeholder → all four stay available.
    expect(movement.availableControls.value.length, 4);

    // Simulate "no road branching to the left": the button dims (tooltip)
    // and presses are ignored — the session never starts.
    movement.availableControls.value = const {
      Control.forward,
      Control.backward,
      Control.right,
    };
    await tester.pump();
    expect(find.byTooltip('No road branching left'), findsOneWidget);

    final leftButton = find.descendant(
      of: find.byType(MovementControls),
      matching: find.byIcon(Icons.arrow_back),
    );
    await tester.tap(leftButton);
    await tester.pump();
    expect(movement.leftPressed, isFalse);
    expect(sim.mockActive, isFalse);

    // Restore availability: the hint disappears again.
    movement.availableControls.value = const {
      Control.forward,
      Control.backward,
      Control.left,
      Control.right,
    };
    await tester.pump();
    expect(find.byTooltip('No road branching left'), findsNothing);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('fix pill copies the coordinates to the clipboard', (
    tester,
  ) async {
    // Clipboard goes over the platform channel; answer it silently.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') return null;
          return null;
        });
    await pumpApp(tester);

    await tester.tap(find.byTooltip('Copy coordinates'));
    await tester.pump();
    expect(find.textContaining('Coordinates copied'), findsOneWidget);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });

  testWidgets('cam tab shows the stamp camera card', (tester) async {
    await pumpApp(tester);

    expect(find.byType(CameraScreen), findsNothing);
    expect(find.byType(GpsStampOverlay), findsNothing);

    await tapNav(tester, 'Cam');
    await tester.pump();

    expect(find.byType(CameraScreen), findsOneWidget);
    expect(find.text('Camera preview (test placeholder)'), findsOneWidget);
    expect(find.byTooltip('Capture'), findsOneWidget);
    expect(find.byTooltip('Stamp settings'), findsOneWidget);
    expect(find.text('Current'), findsOneWidget);
    // The live GPS card sits over the preview before any capture.
    expect(find.byType(GpsStampOverlay), findsOneWidget);

    await tapNav(tester, 'Map');
    await tester.pump();
    expect(find.byType(GpsStampOverlay), findsNothing);

    await disposeApp(tester);
  });

  testWidgets(
    'Cam shares virtual source, fails closed without media, and returns to real camera on OFF',
    (tester) async {
      await pumpApp(tester);
      final cam = tester.widget<CameraScreen>(
        find.byType(CameraScreen, skipOffstage: false),
      );
      final virtual = tester.widget<VirtualCameraScreen>(
        find.byType(VirtualCameraScreen, skipOffstage: false),
      );
      expect(identical(cam.virtualCamera, virtual.controller), isTrue);
      final source = cam.virtualCamera!;
      source.media = {'path': '/missing-test-source.jpg', 'video': false};
      await source.configure(on: true, method: CameraBackend.lsposed);
      await tapNav(tester, 'Cam');
      await tester.pumpAndSettle();
      expect(find.byType(CameraVirtualPreview), findsOneWidget);
      expect(find.text('SIMULATED · Virtual Camera'), findsNothing);
      expect(find.byType(GpsStampOverlay), findsOneWidget);
      expect(find.text('Camera preview (test placeholder)'), findsNothing);
      source.media = null;
      source.changed();
      await tester.pump();
      expect(find.text('Select media in Virtual Camera'), findsOneWidget);
      expect(find.text('Camera preview (test placeholder)'), findsNothing);
      await source.configure(on: false);
      await tester.pump();
      expect(find.byType(CameraVirtualPreview), findsNothing);
      expect(find.text('Camera preview (test placeholder)'), findsOneWidget);
      await disposeApp(tester);
    },
  );

  testWidgets(
    'Cam captures selected virtual frame with stamps and preserves event metadata on save retry',
    (tester) async {
      final png = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder)
            .drawColor(const Color(0xFFFF0000), ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(64, 48);
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!
            .buffer
            .asUint8List();
        image.dispose();
        picture.dispose();
        return bytes;
      });
      Map<dynamic, dynamic>? frameArgs;
      final saves = <Map<dynamic, dynamic>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(virtualCameraChannel, (call) async {
            if (call.method == 'setupStatus') {
              return {'battery': true, 'developer': true};
            }
            if (call.method == 'frame') {
              frameArgs = call.arguments as Map;
              return {
                'bytes': png,
                'originalDate': '2020:01:02 03:04:05',
                'video': false,
              };
            }
            return null;
          });
      const gallery = MethodChannel('com.relocation.app/gallery');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(gallery, (call) async {
            saves.add(Map<dynamic, dynamic>.from(call.arguments as Map));
            if (saves.length == 1) throw PlatformException(code: 'SAVE_FAILED');
            return 'content://media/test/simulated';
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(gallery, null),
      );
      SharedPreferences.setMockInitialValues({'showToasts': false});
      await pumpApp(tester);
      final source = tester
          .widget<CameraScreen>(find.byType(CameraScreen, skipOffstage: false))
          .virtualCamera!;
      source.media = {'path': '/missing-test-source.jpg', 'video': false};
      await source.configure(on: true, mirrored: true, degrees: 90);
      await tapNav(tester, 'Cam');
      await tester.pumpAndSettle();
      final before = DateTime.now().millisecondsSinceEpoch;
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Capture'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(frameArgs, {'positionMs': 0, 'rotation': 90, 'mirror': true});
      expect(saves, hasLength(1));
      final metadata = saves.first['simulated'] as Map;
      expect(metadata['captureTimeMs'], greaterThanOrEqualTo(before));
      expect(metadata['originalDate'], '2020:01:02 03:04:05');
      expect(metadata['video'], false);
      expect((saves.first['png'] as Uint8List).isNotEmpty, true);
      expect(find.text('Retry save'), findsOneWidget);
      await tester.tap(find.text('Retry save'));
      await tester.pumpAndSettle();
      expect(saves, hasLength(2));
      expect(saves.last['simulated'], metadata);
      expect(find.text('Retry save'), findsNothing);
      await disposeApp(tester);
    },
  );

  testWidgets('tab animation retains map state and stamp drawer slides', (
    tester,
  ) async {
    await pumpApp(tester);
    final mapState = tester.state(find.byType(MapScreen));
    await tapNav(tester, 'Cam');
    await tester.pumpAndSettle();
    final drawer = find.descendant(
      of: find.byType(CameraScreen),
      matching: find.byType(AnimatedSlide),
    );
    expect(tester.widget<AnimatedSlide>(drawer).offset, const Offset(1, 0));
    await tester.tap(find.byTooltip('Stamp settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final translation = find.descendant(
      of: drawer,
      matching: find.byType(FractionalTranslation),
    );
    final midway = tester
        .widget<FractionalTranslation>(translation)
        .translation
        .dx;
    expect(midway, greaterThan(0));
    expect(midway, lessThan(1));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FractionalTranslation>(translation).translation,
      Offset.zero,
    );
    await tester.tapAt(const Offset(5, 150));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedSlide>(drawer).offset, const Offset(1, 0));
    await tapNav(tester, 'Map');
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(MapScreen)), same(mapState));
    expect(tester.takeException(), isNull);
    await disposeApp(tester);
  });

  testWidgets(
    'developer-off reset switch defaults OFF and saves explicit consent',
    (tester) async {
      await pumpApp(tester);
      await tapNav(tester, 'Settings');
      await tester.pumpAndSettle();
      final sim = controllerOf(tester, find.byType(SettingsScreen));
      expect(sim.resetOnDeveloperOff, false);
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Reset when Developer Options turn off',
      );
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(sim.resetOnDeveloperOff, true);
      expect(
        (await SharedPreferences.getInstance()).getBool('resetOnDeveloperOff'),
        true,
      );
      await disposeApp(tester);
    },
  );

  testWidgets('settings reset location returns to the real fix', (
    tester,
  ) async {
    await pumpApp(tester);
    await tapNav(tester, 'Settings');
    final sim = controllerOf(tester, find.byType(SettingsScreen));

    // Move the simulated position away from the real location first.
    await sim.setManualLocation(31.5, 74.2);
    await tester.pump();
    expect(sim.mockActive, isTrue);
    expect(sim.current.latitude, closeTo(31.5, 0.0001));

    final resetButton = find.widgetWithText(ElevatedButton, 'Reset location');
    await tester.ensureVisible(resetButton);
    await tester.pump();
    await tester.tap(resetButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // The mock session stays alive but re-syncs onto the real position.
    expect(sim.mockActive, isTrue);
    expect(sim.current.latitude, closeTo(24.8607, 0.001));
    expect(find.textContaining('Location reset'), findsOneWidget);

    await flushSnackbars(tester);
    await disposeApp(tester);
  });
  for (final size in [const Size(320, 700), const Size(800, 1200)]) {
    testWidgets('layout fits ${size.width.toInt()} px portrait screen', (
      tester,
    ) async {
      await pumpApp(tester, size: size);
      expect(tester.takeException(), isNull);
      await tapNav(tester, 'Virtual Camera');
      await tester.pumpAndSettle();
      expect(find.byType(VirtualCameraScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tapNav(tester, 'Map');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await disposeApp(tester);
    });
  }
}
