import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Saves a composed photo into the device gallery (MediaStore on Android).
///
/// Channel: com.relocation.app/gallery
///
/// The native side decodes the PNG, compresses it to JPEG (quality 95) and
/// inserts it into `Pictures/LocationStamp` — writes only complete files
/// (IS_PENDING on API 29+), so no corrupt or duplicate entries appear. The
/// returned path/URI exists only after the bytes are on disk.
class GalleryService {
  static const MethodChannel _channel = MethodChannel(
    'com.relocation.app/gallery',
  );

  /// Saves [png] as `fileName` and returns the saved path/URI.
  /// Throws [PlatformException] when the save fails (including
  /// `STORAGE_PERMISSION` on Android 6–9, which is requested once and retried).
  static Future<String> savePhoto(
    Uint8List png, {
    required String fileName,
    Map<String, Object?>? simulated,
  }) async {
    try {
      return await _invoke(png, fileName, simulated);
    } on PlatformException catch (e) {
      if (e.code == 'STORAGE_PERMISSION' && Platform.isAndroid) {
        final status = await Permission.storage.request();
        if (status.isGranted) return await _invoke(png, fileName, simulated);
      }
      rethrow;
    }
  }

  static Future<String> _invoke(
    Uint8List png,
    String fileName,
    Map<String, Object?>? simulated,
  ) async {
    final path = await _channel.invokeMethod<String>(
      'saveJpeg',
      <String, Object>{
        'png': png,
        'fileName': fileName,
        'simulated': ?simulated,
      },
    );
    if (path == null || path.isEmpty) {
      throw PlatformException(code: 'SAVE_FAILED', message: 'No path returned');
    }
    return path;
  }
}
