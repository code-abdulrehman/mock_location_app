import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:relocation/screens/setup_screen.dart';
import 'package:relocation/feature/virtualcamera/virtual_camera_controller.dart';

void main() {
  testWidgets('missing grants show accordion and prevent navigation', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          virtualCameraChannel,
          (call) async => {'battery': false, 'developer': false},
        );
    const permissions = MethodChannel(
      'flutter.baseflow.com/permissions/methods',
    );
    const location = MethodChannel('com.example.location_override/location');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissions, (_) async => 0);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(location, (_) async => false);
    await tester.pumpWidget(const MaterialApp(home: SetupGate()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Welcome to Relocation'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(ExpansionTile), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(virtualCameraChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissions, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(location, null);
  });
}
