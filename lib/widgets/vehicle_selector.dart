import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';
import '../models/vehicle_type.dart';

/// Five icon chips for vehicle selection (spec §4, §16 widget).
///
/// Selecting a vehicle re-snaps the movement engine in place — it never
/// teleports the position (spec §7).
class VehicleSelector extends StatelessWidget {
  const VehicleSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();
    final selected = sim.vehicleType;

    return Material(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final vehicle in VehicleType.values)
              Tooltip(
                message: vehicle.label,
                child: InkWell(
                  onTap: () =>
                      context.read<SimulationController>().setVehicleType(vehicle),
                  borderRadius: BorderRadius.circular(18),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: vehicle == selected
                          ? Colors.deepPurple
                          : Colors.transparent,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      vehicle.icon,
                      size: 20,
                      color: vehicle == selected
                          ? Colors.white
                          : Colors.white70,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
