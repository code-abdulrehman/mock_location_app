import 'package:maplibre_gl/maplibre_gl.dart';

enum MapStyle { threeD, light, dark }

/// OpenFreeMap public styles: free, unlimited, no API key required.
class MapService {
  MapService._();

  static const MapStyle defaultStyle = MapStyle.threeD;

  static const Map<MapStyle, String> _styleUrls = <MapStyle, String>{
    MapStyle.threeD: 'https://tiles.openfreemap.org/styles/liberty',
    MapStyle.light: 'https://tiles.openfreemap.org/styles/positron',
    MapStyle.dark: 'https://tiles.openfreemap.org/styles/dark',
  };

  static String styleUrl(MapStyle style) => _styleUrls[style]!;

  static const LatLng defaultTarget = LatLng(24.8607, 67.0011);

  static const CameraPosition defaultCamera = CameraPosition(
    target: defaultTarget,
    zoom: 17.5,
    tilt: 58,
  );
}
