import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/movement_controller.dart';
import '../controllers/simulation_controller.dart';
import '../models/simulation_state.dart';

/// Game-style directional controls (spec §6): LEFT/RIGHT on the left side,
/// FWD/BACK on the right side. Press-and-hold semantics via raw pointer
/// events so a finger drag off the button releases cleanly.
///
/// Directions without a usable road right now (no branch to the left, no
/// road to reverse onto, …) render dimmed and ignore presses — the set is
/// supplied by [MovementController.availableControls].
class MovementControls extends StatelessWidget {
  const MovementControls({super.key});

  Future<void> _handleDown(
    BuildContext context,
    Control control,
  ) async {
    final sim = context.read<SimulationController>();
    if (!sim.movement.availableControls.value.contains(control)) return;
    if (sim.state == SimulationState.starting ||
        sim.state == SimulationState.stopping) {
      return;
    }
    sim.movement.press(control);
    // Manual input cancels an active autopilot — refresh so the status
    // strip (autopilot-only) disappears immediately.
    sim.refresh();
    if (!sim.engineShouldRun) {
      // First interaction auto-starts the full §11 sequence (spec).
      final result = await sim.ensureSession();
      if (!result.success) {
        sim.movement.release(control);
        if (result.message != null) {
          sim.showToast(result.message!, error: true);
        }
      }
    }
  }

  void _handleUp(BuildContext context, Control control) {
    final sim = context.read<SimulationController>();
    sim.movement.release(control);
    sim.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();
    final movement = sim.movement;

    return ValueListenableBuilder<Set<Control>>(
      valueListenable: movement.availableControls,
      builder: (context, available, _) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            // Left cluster: turn left / turn right.
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _HoldButton(
                  icon: Icons.arrow_back,
                  label: 'LEFT',
                  active: movement.leftPressed,
                  enabled: available.contains(Control.left),
                  disabledHint: 'No road branching left',
                  onDown: () => _handleDown(context, Control.left),
                  onUp: () => _handleUp(context, Control.left),
                ),
                const SizedBox(width: 10),
                _HoldButton(
                  icon: Icons.arrow_forward,
                  label: 'RIGHT',
                  active: movement.rightPressed,
                  enabled: available.contains(Control.right),
                  disabledHint: 'No road branching right',
                  onDown: () => _handleDown(context, Control.right),
                  onUp: () => _handleUp(context, Control.right),
                ),
              ],
            ),
            // Right cluster: forward / backward.
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _HoldButton(
                  icon: Icons.arrow_upward,
                  label: 'FWD',
                  active: movement.forwardPressed,
                  enabled: available.contains(Control.forward),
                  disabledHint: 'No road ahead',
                  onDown: () => _handleDown(context, Control.forward),
                  onUp: () => _handleUp(context, Control.forward),
                ),
                const SizedBox(height: 10),
                _HoldButton(
                  icon: Icons.arrow_downward,
                  label: 'BACK',
                  active: movement.backwardPressed,
                  enabled: available.contains(Control.backward),
                  disabledHint: 'Cannot reverse here',
                  onDown: () => _handleDown(context, Control.backward),
                  onUp: () => _handleUp(context, Control.backward),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _HoldButton extends StatefulWidget {
  const _HoldButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.enabled,
    required this.disabledHint,
    required this.onDown,
    required this.onUp,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool enabled;
  final String disabledHint;
  final VoidCallback onDown;
  final VoidCallback onUp;

  @override
  State<_HoldButton> createState() => _HoldButtonState();
}

class _HoldButtonState extends State<_HoldButton> {
  bool _pointerDown = false;

  bool get _pressed => widget.enabled && (_pointerDown || widget.active);

  void _down(PointerDownEvent event) {
    if (!widget.enabled) return;
    setState(() => _pointerDown = true);
    widget.onDown();
  }

  void _up(PointerEvent event) {
    if (!_pointerDown) return;
    setState(() => _pointerDown = false);
    widget.onUp();
  }

  @override
  Widget build(BuildContext context) {
    Widget button = Listener(
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 80),
        opacity: widget.enabled ? (_pressed ? 1 : 0.75) : 0.3,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 80),
          scale: _pressed ? 1.08 : 1,
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: _pressed ? Colors.deepPurple : Colors.black87,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white54, width: 1.5),
              boxShadow: const [
                BoxShadow(color: Colors.black38, blurRadius: 6),
              ],
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(widget.icon, color: Colors.white, size: 24),
                Text(
                  widget.label,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!widget.enabled) {
      button = Tooltip(message: widget.disabledHint, child: button);
    }
    return button;
  }
}
