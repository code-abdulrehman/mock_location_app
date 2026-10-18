import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/simulation_constants.dart';
import '../controllers/simulation_controller.dart';
import '../models/app_toast.dart';
import '../models/simulated_location.dart';
import '../widgets/simulation_status.dart';
import 'camera_screen.dart';
import '../feature/virtualcamera/virtual_camera_screen.dart';
import '../feature/virtualcamera/virtual_camera_controller.dart';
import 'map_screen.dart';
import 'settings_screen.dart';

/// Existing map and stamp camera, plus isolated virtual simulation.
///
/// - The Map tab opens first (default index 0).
/// - IndexedStack keeps every tab's state alive while switching (spec §8).
/// - The status strip above the NavigationBar renders the SAME status/action
///   UI on all tabs, so Start/Pause/Stop and the RUNNING state are
///   always visible and reachable.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell>
    with SingleTickerProviderStateMixin {
  /// Map is the default tab.
  static const int _mapTab = 0;
  static const int _cameraTab = 2;
  static const int _settingsTab = 3;

  final _virtualCamera = VirtualCameraController();
  int _index = _mapTab;
  late final AnimationController _transition = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1,
  );
  late final Animation<double> _fade = Tween(
    begin: 0.8,
    end: 1.0,
  ).animate(CurvedAnimation(parent: _transition, curve: Curves.easeOut));
  late final Animation<Offset> _slide = Tween(
    begin: const Offset(0.025, 0),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _transition, curve: Curves.easeOutCubic));

  void _selectTab(int value) {
    if (value == _index) return;
    setState(() => _index = value);
    if (MediaQuery.disableAnimationsOf(context)) {
      _transition.value = 1;
    } else {
      _transition.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _transition.dispose();
    _virtualCamera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    // The RUNNING/Pause/Stop strip only appears while the autopilot drives
    // (spec: status line in autopilot mode only) — and the autopilot options
    // are hidden for now (autopilotEnabled = false), so it never shows.
    final showStrip =
        SimulationConstants.autopilotEnabled && sim.movement.autopilotActive;

    final navigationBar = NavigationBar(
      selectedIndex: _index,
      onDestinationSelected: _selectTab,
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.map_outlined),
          selectedIcon: Icon(Icons.map),
          label: 'Map',
        ),
        NavigationDestination(
          icon: Icon(Icons.video_camera_back_outlined),
          selectedIcon: Icon(Icons.video_camera_back),
          label: 'Virtual Camera',
        ),
        NavigationDestination(
          icon: Icon(Icons.photo_camera_outlined),
          selectedIcon: Icon(Icons.photo_camera),
          label: 'Cam',
        ),
        NavigationDestination(
          icon: Icon(Icons.settings_outlined),
          selectedIcon: Icon(Icons.settings),
          label: 'Settings',
        ),
      ],
    );

    // Keep the IndexedStack at a stable element path: transitions never
    // recreate the map, discard settings, or duplicate camera ownership.
    final stack = FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: IndexedStack(
          index: _index,
          children: [
            const MapScreen(),
            VirtualCameraScreen(
              visible: _index == 1,
              controller: _virtualCamera,
            ),
            CameraScreen(
              visible: _index == _cameraTab,
              virtualCamera: _virtualCamera,
            ),
            SettingsScreen(visible: _index == _settingsTab),
          ],
        ),
      ),
    );

    // Top-of-screen toasts (portrait: stacked vertically, landscape: laid
    // out horizontally). Rendered once for every tab.
    final toastOverlay = Positioned(
      top: MediaQuery.paddingOf(context).top + 8,
      left: isLandscape ? 60 : 12,
      right: 12,
      child: _ToastOverlay(landscape: isLandscape),
    );

    // Landscape: the shell (tab bar) is hidden entirely for a full-screen
    // map; a back button returns the screen to portrait where the tabs and
    // all controls live.
    if (isLandscape) {
      return Scaffold(
        body: Stack(
          children: [
            Positioned.fill(child: stack),
            Positioned(
              top: MediaQuery.paddingOf(context).top + 4,
              left: 4,
              child: Material(
                color: Colors.black54,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'Back to portrait',
                  color: Colors.white,
                  icon: const Icon(Icons.screen_rotation),
                  onPressed: _returnToPortrait,
                ),
              ),
            ),
            if (showStrip)
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _SharedStatusStrip(),
              ),
            toastOverlay,
          ],
        ),
      );
    }

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: Column(
              children: [
                Expanded(child: stack),
                if (showStrip) const _SharedStatusStrip(),
              ],
            ),
          ),
          toastOverlay,
        ],
      ),
      bottomNavigationBar: navigationBar,
    );
  }

  /// Forces the app back to portrait (the tab bar only exists there), then
  /// re-enables all orientations so the user can rotate again later.
  Future<void> _returnToPortrait() async {
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 350));
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }
}

/// Toasts anchored to the top of the screen: a vertical stack in portrait,
/// a horizontal run in landscape (spec §12).
class _ToastOverlay extends StatelessWidget {
  const _ToastOverlay({required this.landscape});

  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();

    return IgnorePointer(
      child: ValueListenableBuilder<List<AppToast>>(
        valueListenable: sim.toasts,
        builder: (context, toasts, _) {
          if (toasts.isEmpty) return const SizedBox.shrink();
          final chips = [for (final toast in toasts) _ToastChip(toast: toast)];
          if (landscape) {
            return Wrap(spacing: 8, runSpacing: 8, children: chips);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < chips.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                chips[i],
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ToastChip extends StatelessWidget {
  const _ToastChip({required this.toast});

  final AppToast toast;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: toast.error ? Colors.red.shade700 : Colors.green.shade700,
      borderRadius: BorderRadius.circular(10),
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              toast.error ? Icons.error_outline : Icons.check_circle_outline,
              size: 16,
              color: Colors.white,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                toast.message,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
          ],
        ),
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
