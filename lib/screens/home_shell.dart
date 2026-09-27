import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';
import '../models/simulated_location.dart';
import '../widgets/simulation_status.dart';
import 'location_screen.dart';
import 'map_screen.dart';
import 'settings_screen.dart';

/// Three-tab shell: [Location Override | Map | Settings].
///
/// - The Map tab opens first (default index 1).
/// - IndexedStack keeps every tab's state alive while switching (spec §8).
/// - The status strip above the NavigationBar renders the SAME status/action
///   UI on all three tabs, so Start/Pause/Stop and the RUNNING state are
///   always visible and reachable.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  /// Map is the default tab.
  static const int _mapTab = 1;
  static const int _settingsTab = 2;

  int _index = _mapTab;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: IndexedStack(
              index: _index,
              children: [
                const LocationScreen(),
                MapScreen(
                  onOpenSettings: () => setState(() => _index = _settingsTab),
                ),
                const SettingsScreen(),
              ],
            ),
          ),
          const _SharedStatusStrip(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.location_on_outlined),
            selectedIcon: Icon(Icons.location_on),
            label: 'Override',
          ),
          NavigationDestination(
            icon: Icon(Icons.map_outlined),
            selectedIcon: Icon(Icons.map),
            label: 'Map',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Settings',
          ),
        ],
      ),
    );
  }
}

/// Identical simulation status + actions on every tab (spec §8 sharing).
class _SharedStatusStrip extends StatelessWidget {
  const _SharedStatusStrip();

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();

    return Material(
      color: Colors.black87,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              const Expanded(child: SimulationStatus()),
              const SizedBox(width: 8),
              ValueListenableBuilder<SimulatedLocation>(
                valueListenable: sim.fix,
                builder: (context, fix, _) {
                  final kmh = (fix.speedMps * 3.6).round();
                  return Text(
                    '$kmh km/h',
                    style: TextStyle(
                      color: kmh > 0 ? Colors.greenAccent : Colors.white38,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
