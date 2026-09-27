import 'package:flutter/material.dart';

/// The five vehicle types available in the simulator.
enum VehicleType {
  walking(Icons.directions_walk, 'Walking'),
  bicycle(Icons.directions_bike, 'Bicycle'),
  motorcycle(Icons.motorcycle, 'Motorcycle'),
  car(Icons.directions_car, 'Car'),
  bus(Icons.directions_bus, 'Bus');

  const VehicleType(this.icon, this.label);

  final IconData icon;
  final String label;
}
