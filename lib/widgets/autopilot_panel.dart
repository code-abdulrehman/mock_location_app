import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:provider/provider.dart';

import '../controllers/simulation_controller.dart';
import '../services/road_matching_service.dart';

/// Destination card with Start/Stop Autopilot + Clear (spec §10).
///
/// Hidden while no destination exists (long-press on the map to set one).
/// Starting the autopilot runs the full session-start sequence first, so the
/// vehicle never "drives" without an active native publisher.
class AutopilotPanel extends StatelessWidget {
  const AutopilotPanel({super.key});

  Future<void> _start(
    BuildContext context,
    SimulationController sim,
    LatLng destination,
  ) async {
    final session = await sim.ensureSession();
    if (!session.success) {
      if (session.message != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(session.message!),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
      return;
    }
    final ok = await sim.movement.startAutopilot(destination);
    if (!ok && context.mounted) {
      final reason = sim.movement.statusMessage.value ??
          'No road route found to the destination';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(reason),
          backgroundColor: Colors.red.shade700,
        ),
      );
    } else if (ok) {
      sim.setCameraFollow(true);
    }
    sim.refresh();
  }

  String _formatDistance(double meters) =>
      meters < 1000 ? '${meters.round()} m' : '${(meters / 1000).toStringAsFixed(2)} km';

  String _formatEta(double meters, double speedKmh) {
    final hours = meters / (speedKmh.clamp(1, double.infinity) / 3.6);
    final minutes = hours * 60;
    if (minutes < 1) return '<1 min';
    if (minutes < 60) return '${minutes.round()} min';
    final h = minutes ~/ 60;
    final m = (minutes % 60).round();
    return '$h h $m min';
  }

  @override
  Widget build(BuildContext context) {
    final sim = context.watch<SimulationController>();
    final movement = sim.movement;
    final destination = movement.destination;
    if (destination == null) return const SizedBox.shrink();

    final position = movement.position;
    final distance =
        position != null ? haversineMeters(position, destination) : null;
    final active = movement.autopilotActive;

    return Material(
      color: Colors.black87,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.flag, color: Colors.redAccent, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${destination.latitude.toStringAsFixed(5)}, '
                    '${destination.longitude.toStringAsFixed(5)}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  if (distance != null)
                    Text(
                      '${_formatDistance(distance)} away'
                      ' · ETA ${_formatEta(distance, sim.speedKmh)}'
                      ' · ${active ? 'Autopilot active' : 'Ready'}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (active)
              _PanelButton(
                label: 'Stop',
                icon: Icons.stop,
                color: Colors.redAccent,
                onTap: () {
                  movement.cancelAutopilot();
                  sim.refresh();
                },
              )
            else
              _PanelButton(
                label: 'Start',
                icon: Icons.play_arrow,
                color: Colors.green,
                onTap: () => _start(context, sim, destination),
              ),
            IconButton(
              tooltip: 'Clear destination',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                movement.clearDestination();
                sim.refresh();
              },
              icon: const Icon(Icons.close, color: Colors.white54, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

class _PanelButton extends StatelessWidget {
  const _PanelButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
