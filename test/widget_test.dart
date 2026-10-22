import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:provider/provider.dart';
import 'package:relocation/controllers/simulation_controller.dart';
import 'package:relocation/screens/location_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const locationChannel = MethodChannel(
    'com.example.location_override/location',
  );
  const permissionChannel = MethodChannel(
    'flutter.baseflow.com/permissions/methods',
  );

  final List<MethodCall> locationCalls = <MethodCall>[];
  bool mockRunning = false;
  bool mockAppSelected = true;

  setUp(() {
    locationCalls.clear();
    mockRunning = false;
    mockAppSelected = true;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(locationChannel, (MethodCall call) async {
          locationCalls.add(call);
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
              return 1; // granted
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

  Future<void> pumpApp(WidgetTester tester) async {
    // Portrait phone: the tab bar only exists in portrait.
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => SimulationController()..loadSettings(),
        child: const MaterialApp(home: LocationScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// The Map tab is the default; the Phase 1 assertions live on Override.
  Future<void> pumpOverrideTab(WidgetTester tester) async {
    await pumpApp(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> disposeApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  testWidgets('shows the current location and default inputs', (tester) async {
    await pumpOverrideTab(tester);

    expect(find.text('Relocation'), findsOneWidget);
    // Latitude + longitude share a single line (user request).
    expect(find.text('24.860700, 67.001100'), findsOneWidget);
    expect(find.text('GRANTED'), findsOneWidget);
    expect(find.text('Relocation: OFF'), findsOneWidget);

    final latField = tester.widget<TextFormField>(
      find.widgetWithText(TextFormField, '24.8607'),
    );
    expect(latField.controller?.text, '24.8607');

    await disposeApp(tester);
  });

  testWidgets('rejects an out of range latitude', (tester) async {
    await pumpOverrideTab(tester);

    await tester.enterText(
      find.widgetWithText(TextFormField, '24.8607'),
      '120',
    );
    final primaryButton = find.widgetWithText(
      ElevatedButton,
      'Change Location',
    );
    await tester.ensureVisible(primaryButton);
    await tester.pump();
    await tester.tap(primaryButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Must be between -90 and 90'), findsOneWidget);
    expect(find.textContaining('Fix the highlighted fields'), findsOneWidget);
    expect(
      locationCalls.any(
        (MethodCall call) => call.method == 'startMockLocation',
      ),
      isFalse,
    );

    await disposeApp(tester);
  });

  testWidgets('starts the relocation with the entered coordinates', (
    tester,
  ) async {
    await pumpOverrideTab(tester);

    final primaryButton = find.widgetWithText(
      ElevatedButton,
      'Change Location',
    );
    await tester.ensureVisible(primaryButton);
    await tester.pump();
    await tester.tap(primaryButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final startCall = locationCalls.firstWhere(
      (MethodCall call) => call.method == 'startMockLocation',
    );
    final arguments = Map<String, dynamic>.from(
      startCall.arguments as Map<dynamic, dynamic>,
    );
    expect(arguments['latitude'], 24.8607);
    expect(arguments['longitude'], 67.0011);

    expect(find.text('Relocation: ON'), findsOneWidget);
    expect(find.text('Update Coordinates'), findsOneWidget);

    await disposeApp(tester);
  });

  testWidgets('stops a running relocation', (tester) async {
    await pumpOverrideTab(tester);

    final primaryButton = find.widgetWithText(
      ElevatedButton,
      'Change Location',
    );
    await tester.ensureVisible(primaryButton);
    await tester.pump();
    await tester.tap(primaryButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Relocation: ON'), findsOneWidget);

    final stopButton = find.widgetWithText(ElevatedButton, 'Stop Relocation');
    await tester.ensureVisible(stopButton);
    await tester.pump();
    await tester.tap(stopButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(
      locationCalls.any((MethodCall call) => call.method == 'stopMockLocation'),
      isTrue,
    );
    expect(find.text('Relocation: OFF'), findsOneWidget);
    expect(find.text('Change Location'), findsOneWidget);

    await disposeApp(tester);
  });

  testWidgets('warns when the app is not the selected override app', (
    tester,
  ) async {
    mockAppSelected = false;
    await pumpOverrideTab(tester);

    expect(find.text('NOT SELECTED'), findsOneWidget);
    expect(find.text('Relocation App Not Selected'), findsOneWidget);
    expect(
      find.widgetWithText(ElevatedButton, 'Open Developer Settings'),
      findsOneWidget,
    );

    await disposeApp(tester);
  });
}
