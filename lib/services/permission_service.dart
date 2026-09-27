import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Handles the runtime permission flow.
///
/// Permissions are only requested when they are not already granted, so the
/// user is never re-prompted for something that is already allowed.
class PermissionService {
  static Future<bool> hasLocationPermission() async {
    try {
      final status = await Permission.locationWhenInUse.status;
      return status.isGranted || status.isLimited;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<bool> hasNotificationPermission() async {
    try {
      final status = await Permission.notification.status;
      return status.isGranted;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  /// Requests the location permission only when it has not been granted yet.
  static Future<bool> requestLocationPermission() async {
    if (await hasLocationPermission()) return true;
    try {
      final status = await Permission.locationWhenInUse.request();
      return status.isGranted || status.isLimited;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Requests POST_NOTIFICATIONS only when it has not been granted yet.
  /// Notification permission is not a hard requirement for the foreground
  /// service, so a denial is not treated as an error.
  static Future<void> requestNotificationPermission() async {
    if (await hasNotificationPermission()) return;
    try {
      await Permission.notification.request();
    } on PlatformException {
      // Ignored: the service still runs without a visible notification.
    } on MissingPluginException {
      // Ignored.
    }
  }

  static Future<String> describeLocationPermission() async {
    try {
      final status = await Permission.locationWhenInUse.status;
      if (status.isGranted || status.isLimited) return 'GRANTED';
      if (status.isPermanentlyDenied) return 'PERMANENTLY DENIED';
      if (status.isDenied) return 'DENIED';
      if (status.isRestricted) return 'RESTRICTED';
      return status.name.toUpperCase();
    } on PlatformException {
      return 'UNKNOWN';
    } on MissingPluginException {
      return 'UNKNOWN';
    }
  }

  // ------------------------------------------------------------- camera (Cam tab)

  static Future<bool> hasCameraPermission() async {
    try {
      final status = await Permission.camera.status;
      return status.isGranted;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Requests camera access only when it has not been granted yet (Cam tab).
  static Future<bool> requestCameraPermission() async {
    if (await hasCameraPermission()) return true;
    try {
      final status = await Permission.camera.request();
      return status.isGranted;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
