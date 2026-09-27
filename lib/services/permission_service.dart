import 'package:permission_handler/permission_handler.dart';

class PermissionService {
  static Future<bool> hasLocationPermission() async {
    final fineStatus = await Permission.locationWhenInUse.status;
    return fineStatus.isGranted;
  }

  static Future<bool> requestLocationPermission() async {
    return (await Permission.locationWhenInUse.request()).isGranted;
  }
}
