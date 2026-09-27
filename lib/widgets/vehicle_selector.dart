import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';
import '../models/vehicle_type.dart';

/// Vertical list of the five vehicles (spec §4, §16 widget).
///
/// Each row shows the vehicle icon, name and configured speed range; the
/// selected row is highlighted. Selecting a vehicle re-snaps the movement
/// engine in place — it never teleports the position (spec §7).
class VehicleSelector extends StatelessWidget {
  const VehicleSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();
    final selected = sim.vehicleType;

    return Material(
      color: Colors.black87,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final vehicle in VehicleType.values)
              Tooltip(
                message: vehicle.label,
                child: InkWell(
                  onTap: () => context
                      .read<SimulationController>()
                      .setVehicleType(vehicle),
                  borderRadius: BorderRadius.circular(10),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: vehicle == selected
                          ? Colors.deepPurple
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          vehicle.icon,
                          size: 18,
                          color:
                              vehicle == selected ? Colors.white : Colors.white70,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          vehicle.label,
                          style: TextStyle(
                            color: vehicle == selected
                                ? Colors.white
                                : Colors.white70,
                            fontSize: 12,
                            fontWeight: vehicle == selected
                                ? FontWeight.bold
                                : FontWeight.w500,
                          ),
                        ),
                      ],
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
