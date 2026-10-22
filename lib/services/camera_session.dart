import 'package:flutter/foundation.dart';

/// Serializes native camera ownership across tab and app lifecycle changes.
/// An opening camera that becomes hidden is disposed before another can open.
class CameraSession<T> extends ChangeNotifier {
  CameraSession({required this.open, required this.release});

  final Future<T> Function() open;
  final Future<void> Function(T) release;
  Future<void> _queue = Future<void>.value();
  int _generation = 0;
  bool _closed = false;
  T? value;
  bool loading = false;
  Object? error;

  Future<void> start() {
    if (_closed || loading || value != null) return _queue;
    final generation = ++_generation;
    loading = true;
    error = null;
    notifyListeners();
    return _queue = _queue.then((_) async {
      if (_closed || generation != _generation) return;
      try {
        final next = await open();
        if (_closed || generation != _generation) {
          await _release(next);
          return;
        }
        value = next;
      } catch (failure) {
        if (!_closed && generation == _generation) error = failure;
      } finally {
        if (!_closed && generation == _generation) {
          loading = false;
          notifyListeners();
        }
      }
    });
  }

  Future<void> stop() {
    ++_generation;
    loading = false;
    final previous = value;
    value = null;
    if (!_closed) notifyListeners();
    return _queue = _queue.then((_) async {
      if (previous != null) await _release(previous);
    });
  }

  Future<void> _release(T camera) async {
    try {
      await release(camera);
    } catch (_) {
      // The OS may already have released the device on backgrounding.
    }
  }

  @override
  void dispose() {
    _closed = true;
    stop();
    super.dispose();
  }
}
