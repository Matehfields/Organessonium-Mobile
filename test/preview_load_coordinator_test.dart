import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/preview_load_coordinator.dart';

void main() {
  group('PreviewLoadCoordinator', () {
    test('limits remote work to one request', () async {
      final coordinator = PreviewLoadCoordinator(
        maxConcurrency: 1,
        localConcurrency: 2,
      );
      addTearDown(coordinator.dispose);

      final gates = <String, Completer<String?>>{
        'a': Completer<String?>(),
        'b': Completer<String?>(),
      };
      final started = <String>[];
      var active = 0;
      var peakActive = 0;

      PreviewLoadHandle request(String key) {
        return coordinator.request(
          key: key,
          localLookup: () async => null,
          remoteLoad: (_) async {
            started.add(key);
            active++;
            peakActive = active > peakActive ? active : peakActive;
            try {
              return await gates[key]!.future;
            } finally {
              active--;
            }
          },
        );
      }

      final first = request('a');
      final second = request('b');
      await _waitUntil(() => started.length == 1);
      expect(started, ['a']);
      expect(peakActive, 1);

      gates['a']!.complete('a.jpg');
      expect(await first.future, 'a.jpg');
      await _waitUntil(() => started.length == 2);
      expect(started, ['a', 'b']);
      expect(peakActive, 1);

      gates['b']!.complete('b.jpg');
      expect(await second.future, 'b.jpg');
    });

    test('uses configured concurrency when idle', () async {
      final coordinator = PreviewLoadCoordinator(
        maxConcurrency: 2,
        localConcurrency: 2,
      );
      addTearDown(coordinator.dispose);

      final gates = List.generate(3, (_) => Completer<String?>());
      var started = 0;
      var active = 0;
      var peakActive = 0;
      final handles = <PreviewLoadHandle>[];

      for (var index = 0; index < gates.length; index++) {
        handles.add(
          coordinator.request(
            key: '$index',
            localLookup: () async => null,
            remoteLoad: (_) async {
              started++;
              active++;
              peakActive = active > peakActive ? active : peakActive;
              try {
                return await gates[index].future;
              } finally {
                active--;
              }
            },
          ),
        );
      }

      await _waitUntil(() => started == 2);
      expect(peakActive, 2);
      gates[0].complete('0.jpg');
      await _waitUntil(() => started == 3);
      gates[1].complete('1.jpg');
      gates[2].complete('2.jpg');
      expect(await Future.wait(handles.map((handle) => handle.future)), [
        '0.jpg',
        '1.jpg',
        '2.jpg',
      ]);
    });

    test('delivers successful previews as work completes', () async {
      final coordinator = PreviewLoadCoordinator(
        maxConcurrency: 4,
        localConcurrency: 4,
      );
      addTearDown(coordinator.dispose);

      final gates = List.generate(3, (_) => Completer<String?>());
      var started = 0;
      var active = 0;
      var peakActive = 0;
      final handles = <PreviewLoadHandle>[];
      var delivered = 0;

      for (var index = 0; index < gates.length; index++) {
        handles.add(
          coordinator.request(
            key: '$index',
            localLookup: () async => null,
            remoteLoad: (_) async {
              started++;
              active++;
              peakActive = active > peakActive ? active : peakActive;
              try {
                return await gates[index].future;
              } finally {
                active--;
              }
            },
          ),
        );
      }

      for (final handle in handles) {
        unawaited(handle.future.then((_) => delivered++));
      }

      await _waitUntil(() => started == 3);
      for (var index = 0; index < gates.length; index++) {
        gates[index].complete('$index.jpg');
      }
      await _waitUntil(() => coordinator.activeRemote == 0);
      await Future<void>.delayed(const Duration(milliseconds: 24));
      await Future.wait(handles.map((handle) => handle.future));
      expect(peakActive, 3);
      expect(delivered, handles.length);
    });

    testWidgets('limits ready results until the image layer consumes them', (
      tester,
    ) async {
      final coordinator = PreviewLoadCoordinator();
      addTearDown(coordinator.dispose);
      var lookups = 0;
      final handles = [
        for (var index = 0; index < 8; index++)
          coordinator.request(
            key: '$index',
            localLookup: () async {
              lookups++;
              return '$index.jpg';
            },
            remoteLoad: (_) async => throw StateError('Unexpected remote load'),
          ),
      ];
      await tester.pump();
      expect(lookups, 4);
      await tester.pump(const Duration(milliseconds: 16));
      expect(await handles.first.future, '0.jpg');
      expect(lookups, 5);
      await tester.pump(const Duration(milliseconds: 128));
      expect(await handles.last.future, '7.jpg');
    });

    test('visible request jumps ahead of distant queued work', () async {
      final coordinator = PreviewLoadCoordinator(
        maxConcurrency: 1,
        localConcurrency: 3,
      );
      addTearDown(coordinator.dispose);

      final blocker = Completer<String?>();
      final distant = Completer<String?>();
      final visible = Completer<String?>();
      final started = <String>[];

      PreviewLoadHandle request(
        String key,
        Completer<String?> gate,
        PreviewLoadPriority priority,
      ) {
        return coordinator.request(
          key: key,
          priority: priority,
          localLookup: () async => null,
          remoteLoad: (_) async {
            started.add(key);
            return gate.future;
          },
        );
      }

      final blockerHandle = request(
        'blocker',
        blocker,
        PreviewLoadPriority.visible,
      );
      await _waitUntil(() => started.length == 1);
      final distantHandle = request(
        'distant',
        distant,
        PreviewLoadPriority.distant,
      );
      final visibleHandle = request(
        'visible',
        visible,
        PreviewLoadPriority.visible,
      );
      await _waitUntil(() => coordinator.queuedCount >= 2);

      blocker.complete('blocker.jpg');
      await _waitUntil(() => started.length == 2);
      expect(started[1], 'visible');
      visible.complete('visible.jpg');
      await _waitUntil(() => started.length == 3);
      expect(started[2], 'distant');
      distant.complete('distant.jpg');

      expect(await blockerHandle.future, 'blocker.jpg');
      expect(await visibleHandle.future, 'visible.jpg');
      expect(await distantHandle.future, 'distant.jpg');
    });

    test('priority can change while a request is queued', () async {
      final coordinator = PreviewLoadCoordinator(maxConcurrency: 1);
      addTearDown(coordinator.dispose);

      final blocker = Completer<String?>();
      final firstGate = Completer<String?>();
      final secondGate = Completer<String?>();
      final started = <String>[];

      PreviewLoadHandle request(String key, Completer<String?> gate) {
        return coordinator.request(
          key: key,
          localLookup: () async => null,
          remoteLoad: (_) async {
            started.add(key);
            return gate.future;
          },
        );
      }

      final blockerHandle = request('blocker', blocker);
      await _waitUntil(() => started.length == 1);
      final first = request('first', firstGate);
      final second = request('second', secondGate);
      second.updatePriority(PreviewLoadPriority.visible, 0);
      await _waitUntil(() => coordinator.queuedCount >= 2);

      blocker.complete('blocker.jpg');
      await _waitUntil(() => started.length == 2);
      expect(started[1], 'second');
      secondGate.complete('second.jpg');
      await _waitUntil(() => started.length == 3);
      firstGate.complete('first.jpg');

      await Future.wait([blockerHandle.future, first.future, second.future]);
    });

    test('deduplicates subscribers for the same preview', () async {
      final coordinator = PreviewLoadCoordinator(maxConcurrency: 1);
      addTearDown(coordinator.dispose);

      final remoteGate = Completer<String?>();
      var localLookups = 0;
      var remoteLoads = 0;

      PreviewLoadHandle request() {
        return coordinator.request(
          key: 'same',
          localLookup: () async {
            localLookups++;
            return null;
          },
          remoteLoad: (_) async {
            remoteLoads++;
            return remoteGate.future;
          },
        );
      }

      final first = request();
      final second = request();
      await _waitUntil(() => remoteLoads == 1);
      remoteGate.complete('same.jpg');

      expect(await first.future, 'same.jpg');
      expect(await second.future, 'same.jpg');
      expect(localLookups, 1);
      expect(remoteLoads, 1);
    });

    test('a cancelled consumer leaves the shared download running', () async {
      final coordinator = PreviewLoadCoordinator();
      addTearDown(coordinator.dispose);
      final response = Completer<String?>();
      var loads = 0;
      var cancelled = false;
      PreviewLoadHandle request() => coordinator.request(
        key: 'shared',
        localLookup: () async => null,
        remoteLoad: (token) async {
          loads++;
          final path = await response.future;
          cancelled = token.isCancelled;
          return path;
        },
      );

      final leaving = request();
      final staying = request();
      await _waitUntil(() => loads == 1);
      leaving.cancel();
      expect(await leaving.future, isNull);
      response.complete('shared.jpg');
      expect(await staying.future, 'shared.jpg');
      expect(cancelled, isFalse);
      expect(loads, 1);
    });

    test(
      'a legacy preview reserves capacity until its source is ready',
      () async {
        final coordinator = PreviewLoadCoordinator(maxConcurrency: 2);
        addTearDown(coordinator.dispose);
        final source = Completer<String?>();
        final legacy = coordinator.request(
          key: 'legacy',
          remoteCost: 2,
          localLookup: () async => null,
          remoteLoad: (_) => source.future,
        );
        await _waitUntil(() => coordinator.activeRemote == 1);
        var directStarted = false;
        final direct = coordinator.request(
          key: 'direct',
          localLookup: () async => null,
          remoteLoad: (_) async {
            directStarted = true;
            return 'direct.jpg';
          },
        );
        await _waitUntil(() => coordinator.queuedCount == 1);
        expect(directStarted, isFalse);
        source.complete('legacy.jpg');
        expect(await legacy.future, 'legacy.jpg');
        expect(await direct.future, 'direct.jpg');
      },
    );

    test(
      'keeps the replacement preview when an old card is disposed',
      () async {
        final coordinator = PreviewLoadCoordinator();
        addTearDown(coordinator.dispose);

        PreviewLoadHandle request() => coordinator.request(
          key: 'same-image',
          localLookup: () async => 'cached-thumbnail.jpg',
          remoteLoad: (_) async => null,
        );

        final oldCard = request();
        expect(await oldCard.future, 'cached-thumbnail.jpg');

        // Rotation can mount a replacement before the old card is disposed.
        final replacementCard = request();
        oldCard.cancel();

        expect(
          await replacementCard.future.timeout(const Duration(seconds: 2)),
          'cached-thumbnail.jpg',
        );
      },
    );

    test('cancels queued work that leaves the viewport', () async {
      final coordinator = PreviewLoadCoordinator(maxConcurrency: 1);
      addTearDown(coordinator.dispose);

      final blocker = Completer<String?>();
      var cancelledRemoteStarted = false;
      final blockerHandle = coordinator.request(
        key: 'blocker',
        localLookup: () async => null,
        remoteLoad: (_) => blocker.future,
      );
      await _waitUntil(() => coordinator.activeRemote == 1);

      final cancelled = coordinator.request(
        key: 'cancelled',
        localLookup: () async => null,
        remoteLoad: (_) async {
          cancelledRemoteStarted = true;
          return 'unexpected.jpg';
        },
      );
      await _waitUntil(() => coordinator.queuedCount >= 1);
      cancelled.cancel();
      expect(await cancelled.future, isNull);

      blocker.complete('blocker.jpg');
      expect(await blockerHandle.future, 'blocker.jpg');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(cancelledRemoteStarted, isFalse);
    });
  });
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final stopwatch = Stopwatch()..start();
  while (!predicate()) {
    if (stopwatch.elapsed > timeout) {
      fail('Timed out while waiting for an asynchronous preview state.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}
