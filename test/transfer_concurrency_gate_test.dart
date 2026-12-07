import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/transfer_concurrency_gate.dart';

void main() {
  test('shares the configured limit between separate callers', () async {
    final gate = TransferConcurrencyGate(maxConcurrent: 2);
    final blockers = List.generate(3, (_) => Completer<void>());
    var active = 0;
    var peak = 0;
    final started = <int>[];

    Future<void> submit(int index) => gate.run(() async {
      started.add(index);
      active++;
      peak = active > peak ? active : peak;
      await blockers[index].future;
      active--;
    });

    final first = submit(0);
    final second = submit(1);
    final third = submit(2);
    await Future<void>.delayed(Duration.zero);
    expect(started, [0, 1]);
    blockers[0].complete();
    await first;
    await Future<void>.delayed(Duration.zero);
    expect(started, [0, 1, 2]);
    blockers[1].complete();
    blockers[2].complete();
    await Future.wait([second, third]);
    expect(peak, 2);

    await expectLater(
      gate.run<void>(() async => throw StateError('failed')),
      throwsStateError,
    );
    expect(await gate.run(() async => 'next'), 'next');
  });

  test('cancels queued work without starting it or consuming a slot', () async {
    final gate = TransferConcurrencyGate(maxConcurrent: 1);
    final release = await gate.acquire();
    final token = CancelToken();
    var started = false;
    final queued = gate.run(() async {
      started = true;
    }, cancelToken: token);
    final canceled = expectLater(
      queued,
      throwsA(isA<DioException>().having(CancelToken.isCancel, 'cancel', true)),
    );
    token.cancel('test cancellation');
    await canceled;
    expect(started, isFalse);
    release();
    expect(await gate.run(() async => 'next'), 'next');
  });

  test(
    'applies a changed limit and releases each acquired slot once',
    () async {
      final gate = TransferConcurrencyGate(maxConcurrent: 1);
      final releaseFirst = await gate.acquire();
      final second = gate.acquire();
      gate.setMaxConcurrent(2);
      final releaseSecond = await second;
      final third = gate.acquire();
      releaseFirst();
      releaseFirst();
      final releaseThird = await third;
      var fourthStarted = false;
      final fourth = gate.run(() async => fourthStarted = true);
      await Future<void>.delayed(Duration.zero);
      expect(fourthStarted, isFalse);
      releaseSecond();
      await fourth;
      expect(fourthStarted, isTrue);
      releaseThird();
    },
  );

  test(
    'a lower limit lets in-flight transfers finish before admitting work',
    () async {
      final gate = TransferConcurrencyGate(maxConcurrent: 2);
      final first = await gate.acquire();
      final second = await gate.acquire();
      gate.setMaxConcurrent(1);
      var started = false;
      final next = gate.run(() async => started = true);
      expect(gate.activeCount, 2);
      first();
      await Future<void>.delayed(Duration.zero);
      expect(gate.activeCount, 1);
      expect(started, isFalse);
      second();
      await next;
      expect(started, isTrue);
      expect(gate.activeCount, 0);
    },
  );
}
