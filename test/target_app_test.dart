import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:relocation/feature/virtualcamera/virtual_camera_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:relocation/feature/virtualcamera/target_app_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          virtualCameraChannel,
          (call) async => [
            {'label': 'WhatsApp', 'package': 'com.whatsapp'},
            {'label': 'Camera', 'package': 'com.example.camera'},
          ],
        );
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(virtualCameraChannel, null),
  );

  testWidgets('native app selection persists without claiming replacement', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: TargetAppScreen()));
    await tester.pumpAndSettle();
    expect(find.text('WhatsApp'), findsOneWidget);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'WhatsApp'));
    await tester.pumpAndSettle();
    expect(await TargetAppManager().load(), ['com.whatsapp']);
    expect(
      find.textContaining('Camera replacement unavailable'),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Search apps'),
      'Camera',
    );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(CheckboxListTile, 'WhatsApp'), findsNothing);
    expect(find.widgetWithText(CheckboxListTile, 'Camera'), findsOneWidget);
  });

  testWidgets(
    'catalog failure keeps manual selection and internal fallback available',
    (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(virtualCameraChannel, (call) async {
            if (call.method == 'targetApps') {
              throw PlatformException(code: 'UNAVAILABLE');
            }
            return null;
          });
      await tester.pumpWidget(const MaterialApp(home: TargetAppScreen()));
      await tester.pumpAndSettle();
      expect(find.textContaining('Installed apps unavailable'), findsOneWidget);
      expect(find.text('Use internal simulator'), findsOneWidget);
      await tester.tap(find.text('Add package manually'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Package name'),
        'com.example.camera',
      );
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Add target'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add target'));
      await tester.pumpAndSettle();
      expect(await TargetAppManager().load(), ['com.example.camera']);
    },
  );

  testWidgets('last unsupported result stays visible after target closes', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'vc.targets': ['com.example.camera'],
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(virtualCameraChannel, (call) async {
          if (call.method == 'targetApps') return <dynamic>[];
          if (call.method == 'hookStatus') {
            return {
              'hookTargets': {
                'com.example.camera': {
                  'recent': false,
                  'active': false,
                  'phase': 'unsupported',
                },
              },
            };
          }
          return null;
        });
    await tester.pumpWidget(const MaterialApp(home: TargetAppScreen()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Unsupported camera path or Camera2 compatibility disabled',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('feed active'), findsNothing);
    expect(find.textContaining('No recent target handshake'), findsNothing);
  });

  testWidgets(
    'JPEG delivery status never claims the target saved a Gallery file',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'vc.targets': ['com.example.camera'],
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(virtualCameraChannel, (call) async {
            if (call.method == 'targetApps') return <dynamic>[];
            if (call.method == 'hookStatus') {
              return {
                'hookTargets': {
                  'com.example.camera': {
                    'recent': false,
                    'active': false,
                    'phase': 'closed',
                    'captureStage': 'delivered',
                  },
                },
              };
            }
            return null;
          });
      await tester.pumpWidget(const MaterialApp(home: TargetAppScreen()));
      await tester.pumpAndSettle();
      expect(
        find.text('Last capture: JPEG delivered; check target Gallery save'),
        findsOneWidget,
      );
      expect(find.text('Photo saved'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test('target packages validate and persist without enabling hooks', () async {
    SharedPreferences.setMockInitialValues({});
    expect(TargetAppManager.validPackage('com.example.camera'), true);
    expect(TargetAppManager.validPackage('../private/file'), false);
    expect(TargetAppManager.validPackage('not a package'), false);
    final manager = TargetAppManager();
    await manager.save(['com.example.camera']);
    expect(await TargetAppManager().load(), ['com.example.camera']);
  });
}
