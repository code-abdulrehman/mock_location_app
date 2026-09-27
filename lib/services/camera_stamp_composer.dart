import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Everything the GPS stamp shows for one photo. Frozen at the capture
/// moment so the burned-in text can never drift from what was on screen.
class StampData {
  const StampData({
    required this.latitude,
    required this.longitude,
    required this.date,
    required this.time,
    this.address,
    this.gpsValid = true,
  });

  /// Formatted degrees (e.g. `24.860700`).
  final String latitude;
  final String longitude;

  /// e.g. `27 Sep 2026` / `12:11` (device timezone).
  final String date;
  final String time;

  /// Reverse-geocoded place line; null when unavailable (never faked).
  final String? address;

  /// False while the location service has no fix yet.
  final bool gpsValid;
}

/// Which parts of the stamp are rendered (persisted user settings).
class StampOptions {
  const StampOptions({
    this.enabled = true,
    this.showMap = true,
    this.showCoordinates = true,
    this.showAddress = true,
    this.showDateTime = true,
  });

  final bool enabled;
  final bool showMap;
  final bool showCoordinates;
  final bool showAddress;
  final bool showDateTime;
}

/// Geometry of the stamp card computed from the TARGET surface size
/// (image pixels for the saved photo, widget pixels for the live preview).
///
/// Every value is a fraction of `min(width, height)`, so the preview overlay
/// and the burned-in stamp scale with the same proportions — the layout is
/// derived in image space, never copied from screen coordinates (spec §6).
class StampLayout {
  StampLayout.of(
    Size size, {
    required StampOptions options,
    required bool hasMap,
  }) {
    final m = math.min(size.width, size.height);
    margin = m * 0.03;
    pad = m * 0.022;
    gap = m * 0.018;
    radius = m * 0.024;
    fontSizeAddress = m * 0.038;
    fontSizeCoord = m * 0.032;
    fontSizeMeta = m * 0.030;
    fontSizeGps = m * 0.027;
    border = math.max(1.0, m * 0.003);

    mapW = m * 0.19;
    mapH = mapW * 0.75;
    textW = m * 0.46;

    // Row heights (line height = font * 1.30).
    final rows = <double>[];
    if (options.showAddress) rows.add(fontSizeAddress * 1.30);
    if (options.showCoordinates) {
      rows.add(fontSizeCoord * 1.30);
      rows.add(fontSizeCoord * 1.30);
    }
    if (options.showDateTime) rows.add(fontSizeMeta * 1.30);
    rows.add(fontSizeGps * 1.30); // GPS indicator row (always present)
    rowHeights = rows;

    final contentH = rows.fold<double>(0, (sum, h) => sum + h) +
        gap * math.max(rows.length - 1, 0);
    final textBlockH = contentH;
    final minCardH = hasMap ? mapH + 2 * pad : 0;
    cardH = math.max(textBlockH + 2 * pad, minCardH);

    var cardW = pad * 2 + (hasMap ? mapW + gap : 0) + textW;
    final maxW = size.width - 2 * margin;
    if (cardW > maxW) cardW = maxW;
    cardRect = Rect.fromLTWH(
      margin,
      size.height - margin - cardH,
      cardW,
      cardH,
    );

    mapRect = hasMap
        ? Rect.fromLTWH(
            cardRect.left + pad,
            cardRect.top + (cardH - mapH) / 2,
            mapW,
            mapH,
          )
        : null;

    textLeft = cardRect.left + pad + (hasMap ? mapW + gap : 0);

    // Vertically center the text block inside the card, then stack rows.
    var y = cardRect.top + (cardH - contentH) / 2;
    final tops = <double>[];
    for (final h in rows) {
      tops.add(y);
      y += h + gap;
    }
    rowTops = tops;
  }

  late final double margin;
  late final double pad;
  late final double gap;
  late final double radius;
  late final double border;
  late final double fontSizeAddress;
  late final double fontSizeCoord;
  late final double fontSizeMeta;
  late final double fontSizeGps;
  late final double mapW;
  late final double mapH;
  late final double textW;
  late final Rect cardRect;
  late final Rect? mapRect;
  late final double textLeft;
  late final List<double> rowHeights;
  late final List<double> rowTops;
}

/// Paints the GPS stamp card into a canvas — the single implementation used
/// for the burned-in photo (and mirrored 1:1 by `GpsStampOverlay` in the
/// live preview through the same [StampLayout] math).
void paintGpsStamp(
  Canvas canvas,
  Size size, {
  required StampData data,
  required StampOptions options,
  ui.Image? mapImage,
}) {
  if (!options.enabled) return;
  final layout = StampLayout.of(
    size,
    options: options,
    hasMap: mapImage != null,
  );

  // Semi-transparent card: readable over bright and dark frames alike.
  canvas.drawRRect(
    RRect.fromRectAndRadius(layout.cardRect, Radius.circular(layout.radius)),
    Paint()..color = const Color(0xE6000000),
  );

  // Map thumbnail (cover-fit, rounded clip, white border).
  final mapRect = layout.mapRect;
  if (mapImage != null && mapRect != null) {
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(mapRect, Radius.circular(layout.radius * 0.6)),
    );
    final src = Rect.fromLTWH(
      0,
      0,
      mapImage.width.toDouble(),
      mapImage.height.toDouble(),
    );
    final scale = math.max(
      mapRect.width / mapImage.width,
      mapRect.height / mapImage.height,
    );
    final w = mapImage.width * scale;
    final h = mapImage.height * scale;
    canvas.drawImageRect(
      mapImage,
      src,
      Rect.fromCenter(
        center: mapRect.center,
        width: w,
        height: h,
      ),
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
    canvas.drawRRect(
      RRect.fromRectAndRadius(mapRect, Radius.circular(layout.radius * 0.6)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = layout.border
        ..color = Colors.white70,
    );
  }

  var row = 0;
  if (options.showAddress) {
    _drawStampLine(
      canvas,
      data.address ??
          (data.gpsValid ? 'Location unavailable' : 'Waiting for GPS…'),
      Offset(layout.textLeft, layout.rowTops[row]),
      fontSize: layout.fontSizeAddress,
      width: layout.textW,
      bold: true,
      color: data.address != null ? Colors.white : Colors.white70,
    );
    row++;
  }
  if (options.showCoordinates) {
    _drawStampLine(
      canvas,
      'LAT  ${data.latitude}',
      Offset(layout.textLeft, layout.rowTops[row]),
      fontSize: layout.fontSizeCoord,
      width: layout.textW,
      color: data.gpsValid ? Colors.white : Colors.white70,
    );
    row++;
    _drawStampLine(
      canvas,
      'LON  ${data.longitude}',
      Offset(layout.textLeft, layout.rowTops[row]),
      fontSize: layout.fontSizeCoord,
      width: layout.textW,
      color: data.gpsValid ? Colors.white : Colors.white70,
    );
    row++;
  }
  if (options.showDateTime) {
    _drawStampLine(
      canvas,
      '${data.date}  ${data.time}',
      Offset(layout.textLeft, layout.rowTops[row]),
      fontSize: layout.fontSizeMeta,
      width: layout.textW,
      color: Colors.white,
    );
    row++;
  }

  // GPS indicator: green dot + label when fixed, amber while locating.
  final top = layout.rowTops[row];
  final r = layout.fontSizeGps * 0.30;
  canvas.drawCircle(
    Offset(layout.textLeft + r, top + layout.fontSizeGps * 0.65),
    r,
    Paint()..color = data.gpsValid ? Colors.greenAccent : Colors.amber,
  );
  _drawStampLine(
    canvas,
    data.gpsValid ? 'GPS' : 'LOCATING…',
    Offset(layout.textLeft + r * 2 + layout.gap * 0.6, top),
    fontSize: layout.fontSizeGps,
    width: layout.textW,
    bold: true,
    color: data.gpsValid ? Colors.greenAccent : Colors.amber,
  );
}

void _drawStampLine(
  Canvas canvas,
  String text,
  Offset offset, {
  required double fontSize,
  required double width,
  bool bold = false,
  Color color = Colors.white,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        height: 1.30,
        fontWeight: bold ? FontWeight.bold : FontWeight.w600,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: width);
  painter.paint(canvas, offset);
}

/// Result of a composition: PNG bytes at the FRAME's own resolution
/// (never resized, never cropped) plus its dimensions.
class StampedPhoto {
  const StampedPhoto({
    required this.bytes,
    required this.width,
    required this.height,
  });

  final Uint8List bytes;
  final int width;
  final int height;
}

/// Burns the GPS stamp into the captured camera frame.
///
/// - [frame] is the real JPEG from `CameraController.takePicture()` (never a
///   screenshot of the UI) — decoded at its native resolution, so the output
///   keeps the exact aspect ratio and quality of the shot.
/// - The stamp is rendered with [StampLayout] computed in IMAGE space, so it
///   matches the live preview overlay proportionally.
/// - Returns null when the frame cannot be decoded — a broken frame is never
///   replaced by a fabricated picture.
Future<StampedPhoto?> composeStamp({
  required Uint8List frame,
  Uint8List? mapImage,
  required StampData data,
  StampOptions options = const StampOptions(),
}) async {
  try {
    final photo = await _decodeImage(frame);
    if (photo == null) return null;
    final width = photo.width;
    final height = photo.height;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, width, height));
    canvas.drawImage(photo, Offset.zero, Paint());

    if (options.enabled) {
      ui.Image? thumb;
      if (mapImage != null) thumb = await _decodeImage(mapImage);
      paintGpsStamp(
        canvas,
        Size(width.toDouble(), height.toDouble()),
        data: data,
        options: options,
        mapImage: thumb,
      );
    }

    final picture = recorder.endRecording();
    final out = await picture.toImage(width, height);
    final png = await out.toByteData(format: ui.ImageByteFormat.png);
    out.dispose();
    if (png == null) return null;
    return StampedPhoto(
      bytes: png.buffer.asUint8List(),
      width: width,
      height: height,
    );
  } catch (_) {
    return null;
  }
}

Future<ui.Image?> _decodeImage(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  } catch (_) {
    return null;
  }
}
