/// A transient in-app message rendered at the top of the shell (spec §12:
/// toasts sit at the screen top — vertically stacked in portrait, laid out
/// horizontally in landscape).
class AppToast {
  const AppToast({
    required this.id,
    required this.message,
    this.error = false,
  });

  /// Unique id so removals only drop the expired toast.
  final int id;
  final String message;
  final bool error;
}
