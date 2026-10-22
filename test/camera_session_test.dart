import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:relocation/services/camera_session.dart';

void main() {
  test(
    'first open stays loading until the native controller is ready',
    () async {
      final pending = Completer<String>();
      final session = CameraSession<String>(
        open: () => pending.future,
        release: (_) async {},
      );
      final start = session.start();
      expect(session.loading, true);
      expect(session.error, isNull);
      expect(session.value, isNull);
      pending.complete('rear');
      await start;
      expect(session.value, 'rear');
      expect(session.loading, false);
      session.dispose();
    },
  );

  test(
    'hiding during initialization releases stale camera before reopening',
    () async {
      final pending = Completer<String>();
      final events = <String>[];
      var opens = 0;
      final session = CameraSession<String>(
        open: () async {
          events.add('open');
          return ++opens == 1 ? pending.future : 'new';
        },
        release: (value) async => events.add('release:$value'),
      );
      final first = session.start();
      await Future<void>.delayed(Duration.zero);
      session.stop();
      final second = session.start();
      pending.complete('stale');
      await first;
      await second;
      expect(events, ['open', 'release:stale', 'open']);
      expect(session.value, 'new');
      expect(session.error, isNull);
      await session.stop();
      expect(events.last, 'release:new');
      session.dispose();
    },
  );

  test('failed first open can retry without switching camera', () async {
    var opens = 0;
    final session = CameraSession<String>(
      open: () async {
        if (++opens == 1) throw StateError('device busy');
        return 'rear';
      },
      release: (_) async {},
    );
    await session.start();
    expect(session.loading, false);
    expect(session.error, isA<StateError>());
    await session.start();
    expect(session.value, 'rear');
    expect(session.error, isNull);
    session.dispose();
  });

  test(
    'rapid duplicate starts share one native open; tab return opens again',
    () async {
      var opens = 0;
      final session = CameraSession<int>(
        open: () async => ++opens,
        release: (_) async {},
      );
      await Future.wait([session.start(), session.start()]);
      expect(opens, 1);
      await session.stop();
      await session.start();
      expect(opens, 2);
      session.dispose();
    },
  );

  test(
    'dispose during native open releases controller without notification',
    () async {
      final pending = Completer<int>();
      final released = <int>[];
      final session = CameraSession<int>(
        open: () => pending.future,
        release: (value) async => released.add(value),
      );
      final opening = session.start();
      await Future<void>.delayed(Duration.zero);
      session.dispose();
      pending.complete(1);
      await opening;
      expect(released, [1]);
      expect(session.value, isNull);
    },
  );
}
