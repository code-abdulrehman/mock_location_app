import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/vehicle_type.dart';

/// Projected on-map vehicle icon: rotates with the live heading, dims while
/// the simulation is idle. Deliberately a small heading-rotated icon (with a
/// contrast halo) instead of a large badge circle — user feedback: the big
/// circles looked heavy on the map.
class VehicleMarker extends StatelessWidget {
  const VehicleMarker({
    super.key,
    required this.vehicle,
    required this.bearing,
    required this.active,
  });

  /// Visual size of the marker (screen px) — the map centers on this.
  static const double size = 30;

  final VehicleType vehicle;
  final double bearing;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: active ? 1 : 0.5,
      child: Transform.rotate(
        angle: bearing * math.pi / 180,
        child: Icon(
          vehicle.icon,
          size: size,
          color: Colors.deepPurple,
          shadows: const [
            // Light halo keeps it readable on pale tiles, dark drop on
            // dark ones.
            Shadow(color: Colors.white, blurRadius: 3),
            Shadow(
              color: Colors.black54,
              blurRadius: 5,
              offset: Offset(0, 2),
            ),
          ],
        ),
      ),
    );
  }
}

/// Destination pin placed on long-press (autopilot target).
class DestinationPin extends StatelessWidget {
  const DestinationPin({super.key});

  @override
  Widget build(BuildContext context) {
    return const Icon(
      Icons.location_on,
      color: Colors.redAccent,
      size: 40,
      shadows: [
        Shadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 2)),
      ],
    );
  }
}
