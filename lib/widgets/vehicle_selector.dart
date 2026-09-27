import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';
import '../models/vehicle_type.dart';

/// Vehicle picker: a single icon toggle showing ONLY the selected vehicle
/// (spec §16) — tapping it expands/collapses the list of vehicle icons
/// (icons only, no text labels). The same button closes the list, so no
/// separate collapse control is needed.
class VehicleSelector extends StatefulWidget {
  const VehicleSelector({super.key});

  @override
  State<VehicleSelector> createState() => _VehicleSelectorState();
}

class _VehicleSelectorState extends State<VehicleSelector> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();
    final selected = sim.vehicleType;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Material(
          color: Colors.black54,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Tooltip(
              message: 'Switch vehicle',
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Icon(selected.icon, color: Colors.white, size: 20),
              ),
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Material(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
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
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: vehicle == selected
                                  ? Colors.deepPurple
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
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
            ),
          ),
      ],
    );
  }
}
