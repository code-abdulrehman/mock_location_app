import 'package:flutter/material.dart';

import '../services/camera_stamp_composer.dart';

/// Live preview of the GPS stamp card.
///
/// Positions every element with the SAME [StampLayout] math the burned-in
/// painter uses (fractions of the target size), so what you see over the
/// camera preview closely matches the final saved photo — proportions, font
/// sizes, margins and row order are computed in the container's image space,
/// never copied from screen coordinates.
class GpsStampOverlay extends StatelessWidget {
  const GpsStampOverlay({
    super.key,
    required this.data,
    required this.options,
    this.mapChild,
  });

  final StampData data;
  final StampOptions options;

  /// Live map thumbnail widget; only provided when the map option is on.
  final Widget? mapChild;

  @override
  Widget build(BuildContext context) {
    if (!options.enabled) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
          return const SizedBox.shrink();
        }
        final layout = StampLayout.of(
          Size(width, height),
          options: options,
          hasMap: mapChild != null,
        );
        final theme = _StampTheme(layout: layout, data: data, options: options);

        final children = <Widget>[
          // Card background.
          Positioned.fromRect(
            rect: layout.cardRect,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xE6000000),
                borderRadius: BorderRadius.circular(layout.radius),
                border: Border.all(
                  color: Colors.white70,
                  width: layout.border,
                ),
              ),
            ),
          ),
        ];

        final mapRect = layout.mapRect;
        if (mapChild != null && mapRect != null) {
          children.add(
            Positioned.fromRect(
              rect: mapRect,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(layout.radius * 0.6),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Colors.white70,
                      width: layout.border,
                    ),
                  ),
                  child: mapChild,
                ),
              ),
            ),
          );
        }

        var row = 0;
        if (options.showAddress) {
          children.add(theme.line(
            row,
            data.address ??
                (data.gpsValid ? 'Location unavailable' : 'Waiting for GPS…'),
            bold: true,
            color: data.address != null ? Colors.white : Colors.white70,
            fontSize: layout.fontSizeAddress,
          ));
          row++;
        }
        if (options.showCoordinates) {
          children.add(theme.line(
            row,
            'LAT  ${data.latitude}',
            color: data.gpsValid ? Colors.white : Colors.white70,
            fontSize: layout.fontSizeCoord,
          ));
          row++;
          children.add(theme.line(
            row,
            'LON  ${data.longitude}',
            color: data.gpsValid ? Colors.white : Colors.white70,
            fontSize: layout.fontSizeCoord,
          ));
          row++;
        }
        if (options.showDateTime) {
          children.add(theme.line(
            row,
            '${data.date}  ${data.time}',
            color: Colors.white,
            fontSize: layout.fontSizeMeta,
          ));
          row++;
        }

        // GPS indicator row (dot + label).
        final top = layout.rowTops[row];
        final radius = layout.fontSizeGps * 0.30;
        children.add(
          Positioned(
            left: layout.textLeft,
            top: top,
            width: layout.textW,
            height: layout.rowHeights[row],
            child: Row(
              children: [
                Container(
                  width: radius * 2,
                  height: radius * 2,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: data.gpsValid ? Colors.greenAccent : Colors.amber,
                  ),
                ),
                SizedBox(width: layout.gap * 0.6),
                Expanded(
                  child: Text(
                    data.gpsValid ? 'GPS' : 'LOCATING…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: data.gpsValid
                          ? Colors.greenAccent
                          : Colors.amber,
                      fontSize: layout.fontSizeGps,
                      height: 1.30,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        return Stack(children: children);
      },
    );
  }
}

/// Shared text-row positioning for [GpsStampOverlay].
class _StampTheme {
  _StampTheme({
    required this.layout,
    required this.data,
    required this.options,
  });

  final StampLayout layout;
  final StampData data;
  final StampOptions options;

  Widget line(
    int row,
    String text, {
    required double fontSize,
    bool bold = false,
    Color color = Colors.white,
  }) {
    return Positioned(
      left: layout.textLeft,
      top: layout.rowTops[row],
      width: layout.textW,
      height: layout.rowHeights[row],
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          height: 1.30,
          fontWeight: bold ? FontWeight.bold : FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
