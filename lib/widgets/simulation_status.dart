import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';
import '../models/simulation_state.dart';

/// Top status chip + lifecycle controls (spec §11 state machine, §16 widget).
///
/// START runs the full permission -> mock-app -> native start sequence; the
/// button reports the shared [SimulationState], so starting from either tab
/// is visible here.
class SimulationStatus extends StatelessWidget {
  const SimulationStatus({super.key});

  Color _colorFor(SimulationState state) => switch (state) {
        SimulationState.idle => Colors.grey,
        SimulationState.starting || SimulationState.stopping => Colors.blue,
        SimulationState.running => Colors.green,
        SimulationState.paused => Colors.orange,
      };

  String _labelFor(SimulationState state) => switch (state) {
        SimulationState.idle => 'IDLE',
        SimulationState.starting => 'STARTING…',
        SimulationState.running => 'RUNNING',
        SimulationState.paused => 'PAUSED',
        SimulationState.stopping => 'STOPPING…',
      };

  Future<void> _showError(BuildContext context, String message) async {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red.shade700),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();
    final state = sim.state;
    final color = _colorFor(state);

    return Material(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 8),
            Text(
              _labelFor(state),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 12,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(width: 8),
            if (state == SimulationState.idle ||
                state == SimulationState.paused)
              _ActionChip(
                label: state == SimulationState.paused ? 'Resume' : 'Start',
                icon: state == SimulationState.paused
                    ? Icons.play_arrow
                    : Icons.play_circle_outline,
                onTap: () async {
                  final sim = context.read<SimulationController>();
                  final result = await sim.ensureSession();
                  if (!result.success && result.message != null && context.mounted) {
                    await _showError(context, result.message!);
                  }
                },
              ),
            if (state == SimulationState.running)
              _ActionChip(
                label: 'Pause',
                icon: Icons.pause,
                onTap: () => context.read<SimulationController>().pause(),
              ),
            if (state != SimulationState.idle &&
                state != SimulationState.stopping)
              _ActionChip(
                label: 'Stop',
                icon: Icons.stop,
                color: Colors.redAccent,
                onTap: () async {
                  final sim = context.read<SimulationController>();
                  final result = await sim.stop();
                  if (!result.success &&
                      result.message != null &&
                      context.mounted) {
                    await _showError(context, result.message!);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.label,
    required this.icon,
    required this.onTap,
    this.color,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: color ?? Colors.white24,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: Colors.white),
              const SizedBox(width: 4),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
