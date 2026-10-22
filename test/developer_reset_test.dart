import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:relocation/controllers/simulation_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const location = MethodChannel('com.example.location_override/location');
  const permission = MethodChannel('flutter.baseflow.com/permissions/methods');
  bool consent = false, pending = false, mock = false, returnMockFix = false;
  int starts = 0, stops = 0, acknowledgements = 0;
  setUp(() {
    consent = pending = mock = returnMockFix = false;
    starts = stops = acknowledgements = 0;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permission, (call) async => 1);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(location, (call) async {
          switch (call.method) {
            case 'developerResetStatus':
              return {'enabled': consent, 'pending': pending};
            case 'setDeveloperReset':
              consent = call.arguments['enabled'] == true;
              return null;
            case 'acknowledgeDeveloperReset':
              pending = false;
              acknowledgements++;
              return null;
            case 'getCurrentLocation':
            case 'getRealLocation':
              return {
                'latitude': 24.86,
                'longitude': 67.01,
                'isMock': returnMockFix,
              };
            case 'isMockLocationAppSelected':
              return true;
            case 'getMockLocationStatus':
              return mock;
            case 'startMockLocation':
              starts++;
              mock = true;
              return true;
            case 'stopMockLocation':
              stops++;
              mock = false;
              return true;
            default:
              return null;
          }
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(location, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permission, null);
  });
  test(
    'default OFF preserves selected location and does not request reset',
    () async {
      final sim = SimulationController();
      addTearDown(sim.dispose);
      await sim.loadSettings();
      expect(sim.resetOnDeveloperOff, false);
      await sim.setManualLocation(31.5, 74.3);
      pending = true;
      await sim.checkDeveloperReset();
      expect(sim.current.latitude, 31.5);
      expect(sim.mockActive, true);
      expect(stops, 0);
      expect(acknowledgements, 0);
    },
  );
  test('opt-in persists; pending developer OFF stops and resets without restarting injection', () async {
    final sim = SimulationController();
    addTearDown(sim.dispose);
    await sim.loadSettings();
    await sim.setResetOnDeveloperOff(true);
    expect(
      (await SharedPreferences.getInstance()).getBool('resetOnDeveloperOff'),
      true,
    );
    await sim.setManualLocation(31.5, 74.3);
    pending = true;
    final priorStarts = starts;
    await sim.checkDeveloperReset();
    expect(sim.mockActive, false);
    expect(sim.current.latitude, 24.86);
    expect(sim.current.longitude, 67.01);
    expect(stops, 1);
    expect(starts, priorStarts);
    expect(acknowledgements, 1);
    expect(sim.developerResetPending, false);
  });
  test('cached mock fix cannot become a real reset; retries after real GPS returns', () async {
    final sim = SimulationController();
    addTearDown(sim.dispose);
    await sim.loadSettings();
    await sim.setResetOnDeveloperOff(true);
    await sim.setManualLocation(31.5, 74.3);
    pending = true;
    returnMockFix = true;
    await sim.checkDeveloperReset();
    expect(sim.mockActive, false);
    expect(sim.current.latitude, 31.5);
    expect(acknowledgements, 0);
    expect(sim.developerResetPending, true);
    returnMockFix = false;
    await sim.checkDeveloperReset();
    expect(sim.current.latitude, 24.86);
    expect(sim.developerResetPending, false);
    expect(acknowledgements, 1);
  });
  test(
    'turning consent OFF prevents a later automatic location reset',
    () async {
      final sim = SimulationController();
      addTearDown(sim.dispose);
      await sim.loadSettings();
      await sim.setResetOnDeveloperOff(true);
      await sim.setResetOnDeveloperOff(false);
      await sim.setManualLocation(31.5, 74.3);
      pending = true;
      await sim.checkDeveloperReset();
      expect(sim.current.latitude, 31.5);
      expect(stops, 0);
      expect(
        (await SharedPreferences.getInstance()).getBool('resetOnDeveloperOff'),
        false,
      );
    },
  );
  test(
    'withdrawing consent while GPS is pending cancels the coordinate reset',
    () async {
      final sim = SimulationController();
      addTearDown(sim.dispose);
      await sim.loadSettings();
      await sim.setResetOnDeveloperOff(true);
      await sim.setManualLocation(31.5, 74.3);
      pending = true;
      final requested = Completer<void>();
      final fix = Completer<Map<String, dynamic>>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(location, (call) async {
            switch (call.method) {
              case 'developerResetStatus':
                return {'enabled': consent, 'pending': pending};
              case 'setDeveloperReset':
                consent = call.arguments['enabled'] == true;
                if (!consent) pending = false;
                return null;
              case 'stopMockLocation':
                return true;
              case 'getRealLocation':
                requested.complete();
                return fix.future;
              case 'acknowledgeDeveloperReset':
                acknowledgements++;
                return null;
              default:
                return null;
            }
          });
      final reset = sim.checkDeveloperReset();
      await requested.future;
      await sim.setResetOnDeveloperOff(false);
      fix.complete({'latitude': 24.86, 'longitude': 67.01, 'isMock': false});
      await reset;
      expect(sim.current.latitude, 31.5);
      expect(sim.developerResetPending, false);
      expect(acknowledgements, 0);
    },
  );
}
