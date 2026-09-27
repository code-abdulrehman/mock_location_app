import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Saves a composed photo into the device gallery (MediaStore on Android).
///
/// Channel: com.example.mock_location_app/gallery
///
/// The native side decodes the PNG, compresses it to JPEG (quality 95) and
/// inserts it into `Pictures/LocationStamp` — writes only complete files
/// (IS_PENDING on API 29+), so no corrupt or duplicate entries appear. The
/// returned path/URI exists only after the bytes are on disk.
class GalleryService {
  static const MethodChannel _channel =
      MethodChannel('com.example.mock_location_app/gallery');

  /// Saves [png] as `fileName` and returns the saved path/URI.
  /// Throws [PlatformException] when the save fails (including
  /// `STORAGE_PERMISSION` on Android 6–9, which is requested once and retried).
  static Future<String> savePhoto(
    Uint8List png, {
    required String fileName,
  }) async {
    try {
      return await _invoke(png, fileName);
    } on PlatformException catch (e) {
      if (e.code == 'STORAGE_PERMISSION' && Platform.isAndroid) {
        final status = await Permission.storage.request();
        if (status.isGranted) return await _invoke(png, fileName);
      }
      rethrow;
    }
  }

  static Future<String> _invoke(Uint8List png, String fileName) async {
    final path = await _channel.invokeMethod<String>('saveJpeg', <String, Object>{
      'png': png,
      'fileName': fileName,
    });
    if (path == null || path.isEmpty) {
      throw PlatformException(code: 'SAVE_FAILED', message: 'No path returned');
    }
    return path;
  }
}
