import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'controllers/simulation_controller.dart';
import 'screens/setup_screen.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    // The provider lives inside MyApp (not above it) so the app can be
    // pumped directly in widget tests without extra wiring. Settings load is
    // best effort: the controller keeps its defaults when preferences are
    // unavailable (e.g. in tests).
    return ChangeNotifierProvider<SimulationController>(
      create: (_) => SimulationController()..loadSettings(),
      child: MaterialApp(
        title: 'Relocation',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
          useMaterial3: true,
        ),
        darkTheme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.deepPurple,
            brightness: Brightness.dark,
          ),
          useMaterial3: true,
        ),
        home: const SetupGate(),
      ),
    );
  }
}
