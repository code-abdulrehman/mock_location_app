/// Lifecycle of the shared simulation.
///
/// Spec §11: IDLE -> STARTING -> RUNNING <-> PAUSED -> STOPPING -> IDLE.
/// The tab that starts the simulation only reports READY after this flow
/// finishes, so consumers never see a half-initialized publisher.
enum SimulationState {
  idle,
  starting,
  running,
  paused,
  stopping,
}

extension SimulationStateX on SimulationState {
  bool get isActive => this == SimulationState.running || this == SimulationState.paused;

  String get label => switch (this) {
        SimulationState.idle => 'IDLE',
        SimulationState.starting => 'STARTING',
        SimulationState.running => 'RUNNING',
        SimulationState.paused => 'PAUSED',
        SimulationState.stopping => 'STOPPING',
      };
}
