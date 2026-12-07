import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/runtime_memory_service.dart';

const _ample = RuntimeMemoryInfo(
  availableBytes: 2 * 1024 * 1024 * 1024,
  thresholdBytes: 256 * 1024 * 1024,
  lowMemory: false,
  lowRamDevice: false,
  totalBytes: 6 * 1024 * 1024 * 1024,
);

void main() {
  test(
    'concurrent and repeated decisions share one probe until the deadline',
    () async {
      var now = Duration.zero;
      var reads = 0;
      final first = Completer<RuntimeMemoryInfo?>();
      final memory = UploadMemorySampler(
        isAndroid: true,
        elapsed: () => now,
        readMemory: () async => ++reads == 1 ? await first.future : _ample,
      );
      final pending = Future.wait([
        for (var i = 0; i < 30; i++) memory.sample(),
      ]);
      expect(reads, 1);
      first.complete(_ample);
      expect(await pending, everyElement(same(_ample)));
      now = const Duration(seconds: 14);
      expect(await memory.sample(), same(_ample));
      expect(reads, 1);
      now = const Duration(seconds: 15);
      expect(await memory.sample(), same(_ample));
      expect(reads, 2);
    },
  );

  test(
    'pressure discards an in-flight observation and unavailable reads retry',
    () async {
      var now = Duration.zero;
      var reads = 0;
      final stale = Completer<RuntimeMemoryInfo?>();
      final memory = UploadMemorySampler(
        isAndroid: true,
        elapsed: () => now,
        readMemory: () async => switch (++reads) {
          1 => await stale.future,
          2 => throw StateError('fixture probe unavailable'),
          _ => _ample,
        },
      );
      final first = memory.sample();
      memory.onMemoryPressure();
      expect(memory.underPressure, isTrue);
      stale.complete(_ample);
      expect(await first, isNull);
      expect(await memory.sample(), isNull);
      expect(await memory.sample(), isNull);
      expect(reads, 2);
      now = const Duration(seconds: 5);
      expect(await memory.sample(), same(_ample));
      expect(memory.underPressure, isTrue);
      now = const Duration(seconds: 30);
      expect(memory.underPressure, isFalse);
      expect(await memory.sample(), same(_ample));
      expect(reads, 4);
    },
  );
}
