import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/config/discord_limits.dart';
import 'package:organessonium/src/services/archive_splitter.dart';
import 'package:organessonium/src/ui/shell/top_bar_scroll_policy.dart';

void main() {
  group('directUserScrollDelta', () {
    test('keeps slow updates from the active finger gesture', () {
      expect(directUserScrollDelta(hasDragDetails: true, delta: 0.2), 0.2);
    });

    test('rejects ballistic spring updates after the finger is released', () {
      expect(directUserScrollDelta(hasDragDetails: false, delta: -24), isNull);
    });
  });
  group('shouldCaptureRefreshPull', () {
    test('captures the first downward pull that starts at the top', () {
      expect(
        shouldCaptureRefreshPull(
          eligible: true,
          alreadyCaptured: false,
          atTop: true,
          scrollDelta: -8,
        ),
        isTrue,
      );
    });

    test('keeps the gesture captured while the finger reverses upward', () {
      expect(
        shouldCaptureRefreshPull(
          eligible: true,
          alreadyCaptured: true,
          atTop: true,
          scrollDelta: 18,
        ),
        isTrue,
      );
    });

    test('does not steal a regular upward scroll from the header', () {
      expect(
        shouldCaptureRefreshPull(
          eligible: true,
          alreadyCaptured: false,
          atTop: true,
          scrollDelta: 8,
        ),
        isFalse,
      );
    });

    test('does not start a pull after the content left the top edge', () {
      expect(
        shouldCaptureRefreshPull(
          eligible: true,
          alreadyCaptured: false,
          atTop: false,
          scrollDelta: -8,
        ),
        isFalse,
      );
    });
  });

  group('canStartRefreshPull', () {
    test('starts only from an in-range direct drag at the top', () {
      expect(
        canStartRefreshPull(
          isDirectUserDrag: true,
          atTop: true,
          outOfRange: false,
          refreshRunning: false,
        ),
        isTrue,
      );
    });

    test('rejects a gesture while an edge spring is out of range', () {
      expect(
        canStartRefreshPull(
          isDirectUserDrag: true,
          atTop: true,
          outOfRange: true,
          refreshRunning: false,
        ),
        isFalse,
      );
    });

    test('rejects ballistic and already refreshing states', () {
      expect(
        canStartRefreshPull(
          isDirectUserDrag: false,
          atTop: true,
          outOfRange: false,
          refreshRunning: false,
        ),
        isFalse,
      );
      expect(
        canStartRefreshPull(
          isDirectUserDrag: true,
          atTop: true,
          outOfRange: false,
          refreshRunning: true,
        ),
        isFalse,
      );
    });
  });

  group('classifyVerticalScrollEdge', () {
    test('keeps the bottom spring distinct from the refresh edge', () {
      expect(
        classifyVerticalScrollEdge(
          pixels: 1040,
          minScrollExtent: 0,
          maxScrollExtent: 1000,
        ),
        VerticalScrollEdge.bottomOverscroll,
      );
    });

    test('classifies the settled bottom separately from the top', () {
      expect(
        classifyVerticalScrollEdge(
          pixels: 1000,
          minScrollExtent: 0,
          maxScrollExtent: 1000,
        ),
        VerticalScrollEdge.bottom,
      );
    });

    test('keeps a non-scrollable page refreshable at the top', () {
      expect(
        classifyVerticalScrollEdge(
          pixels: 0,
          minScrollExtent: 0,
          maxScrollExtent: 0,
        ),
        VerticalScrollEdge.top,
      );
    });
  });
  group('nextTopBarHiddenOffset', () {
    test('tracks a direct user drag one physical pixel at a time', () {
      final result = nextTopBarHiddenOffset(
        currentOffset: 12,
        scrollDelta: 18,
        maxExtent: 76,
        isDirectUserDrag: true,
        pinned: false,
      );

      expect(result, 30);
    });

    test('accumulates slow subpixel drag updates', () {
      var offset = 0.0;
      for (var index = 0; index < 10; index++) {
        offset = nextTopBarHiddenOffset(
          currentOffset: offset,
          scrollDelta: 0.2,
          maxExtent: 76,
          isDirectUserDrag: true,
          pinned: false,
        );
      }

      expect(offset, closeTo(2, 0.0001));
    });
    test('ignores ballistic updates such as the bottom spring', () {
      final result = nextTopBarHiddenOffset(
        currentOffset: 76,
        scrollDelta: -24,
        maxExtent: 76,
        isDirectUserDrag: false,
        pinned: false,
      );

      expect(result, 76);
    });

    test('stays visible while the selection header is pinned', () {
      final result = nextTopBarHiddenOffset(
        currentOffset: 0,
        scrollDelta: 40,
        maxExtent: 68,
        isDirectUserDrag: true,
        pinned: true,
      );

      expect(result, 0);
    });

    test('clamps movement to the header bounds', () {
      expect(
        nextTopBarHiddenOffset(
          currentOffset: 70,
          scrollDelta: 20,
          maxExtent: 76,
          isDirectUserDrag: true,
          pinned: false,
        ),
        76,
      );
      expect(
        nextTopBarHiddenOffset(
          currentOffset: 6,
          scrollDelta: -20,
          maxExtent: 76,
          isDirectUserDrag: true,
          pinned: false,
        ),
        0,
      );
    });
  });

  test('archive chunks use the app-wide Discord limit', () {
    expect(ArchiveSplitter.splitBytes, discordMaxChunkSizeBytes);
  });
}
