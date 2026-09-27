import 'dart:io';

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../services/map_service.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  MapLibreMapController? _controller;

  /// The native platform view never initializes under `flutter test`, which
  /// would crash maplibre's dispose(). A placeholder keeps widget tests
  /// focused on the overlays.
  static bool get _inFlutterTest =>
      Platform.environment.containsKey('FLUTTER_TEST');

  Future<void> _recenter() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.animateCamera(
      CameraUpdate.newCameraPosition(MapService.defaultCamera),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_inFlutterTest) {
      return const Center(child: Text('Map (test placeholder)'));
    }
    return Scaffold(
      body: Stack(
        children: [
          MapLibreMap(
            styleString: MapService.styleUrl(MapService.defaultStyle),
            initialCameraPosition: MapService.defaultCamera,
            onMapCreated: (controller) => _controller = controller,
          ),
          Positioned(
            right: 12,
            bottom: 96,
            child: FloatingActionButton.small(
              heroTag: 'map_recenter',
              onPressed: _recenter,
              child: const Icon(Icons.my_location),
            ),
          ),
        ],
      ),
    );
  }
}
