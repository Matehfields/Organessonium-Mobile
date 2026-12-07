import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/upload_preparation_gate.dart';

void main() {
  test(
    'runs memory-heavy upload preparation one operation at a time',
    () async {
      final releaseFirst = Completer<void>();
      var active = 0;
      var maximumActive = 0;
      var secondStarted = false;

      final first = UploadPreparationGate.run(() async {
        active++;
        maximumActive = active;
        await releaseFirst.future;
        active--;
      });
      await Future<void>.delayed(Duration.zero);

      final second = UploadPreparationGate.run(() async {
        secondStarted = true;
        active++;
        maximumActive = maximumActive < active ? active : maximumActive;
        active--;
      });
      await Future<void>.delayed(Duration.zero);

      expect(secondStarted, isFalse);
      releaseFirst.complete();
      await Future.wait([first, second]);
      expect(maximumActive, 1);
    },
  );

  test('releases the next preparation after an error', () async {
    await expectLater(
      UploadPreparationGate.run<void>(() async => throw StateError('falha')),
      throwsStateError,
    );

    var ran = false;
    await UploadPreparationGate.run(() async {
      ran = true;
    });
    expect(ran, isTrue);
  });
}
