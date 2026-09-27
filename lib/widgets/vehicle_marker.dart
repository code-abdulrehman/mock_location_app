import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/vehicle_type.dart';

/// Projected on-map vehicle icon: rotates with the live heading, dims while
/// the simulation is idle.
class VehicleMarker extends StatelessWidget {
  const VehicleMarker({
    super.key,
    required this.vehicle,
    required this.bearing,
    required this.active,
  });

  final VehicleType vehicle;
  final double bearing;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: active ? 1 : 0.45,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.deepPurple, width: 2.5),
          boxShadow: const [
            BoxShadow(color: Colors.black45, blurRadius: 6),
          ],
        ),
        child: Transform.rotate(
          angle: bearing * math.pi / 180,
          child: Icon(vehicle.icon, color: Colors.deepPurple, size: 24),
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
