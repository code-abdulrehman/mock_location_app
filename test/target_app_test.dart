import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:relocation/feature/virtualcamera/target_app_screen.dart';

void main() {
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
