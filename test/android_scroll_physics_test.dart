import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/utils/android_scroll_physics.dart';

void main() {
  test('uses the Android spline timing for a fling', () {
    final simulation = AndroidOverScrollerSimulation(
      position: 100,
      velocity: 4000,
    );

    expect(simulation.x(0), 100);
    expect(
      simulation.x(simulation.duration),
      closeTo(100 + simulation.distance, 0.001),
    );
    expect(
      simulation.dx(0),
      greaterThan(simulation.dx(simulation.duration / 2)),
    );
    expect(simulation.isDone(simulation.duration), isTrue);
  });

  test('clamps at the edge and uses the Android simulation in range', () {
    const physics = AndroidOverScrollerScrollPhysics();
    final metrics = FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 5000,
      pixels: 100,
      viewportDimension: 800,
      axisDirection: AxisDirection.down,
      devicePixelRatio: 1,
    );

    expect(
      physics.createBallisticSimulation(metrics, 2000),
      isA<AndroidOverScrollerSimulation>(),
    );
    expect(
      physics.createBallisticSimulation(metrics.copyWith(pixels: 5000), 2000),
      isNull,
    );
  });

  testWidgets('lazy list keeps the same fling trajectory as the grid', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final trajectories = <List<double>>[];
    for (final grid in [true, false]) {
      final controller = ScrollController();
      await tester.pumpWidget(
        MaterialApp(
          scrollBehavior: const MaterialScrollBehavior().copyWith(
            physics: const AndroidOverScrollerScrollPhysics(),
          ),
          home: Scaffold(
            body: grid
                ? GridView.builder(
                    controller: controller,
                    itemCount: 500,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisExtent: 160,
                        ),
                    itemBuilder: (_, index) => Text('File $index'),
                  )
                : ListView.builder(
                    controller: controller,
                    itemCount: 500,
                    itemBuilder: (_, index) => SizedBox(
                      height: [70.0, 300.0, 160.0, 10.0][index % 4],
                      child: Text('Paragraph $index'),
                    ),
                  ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      controller.jumpTo(1000);
      await tester.pumpAndSettle();
      final offsets = <double>[];
      for (final delta in [const Offset(0, -200), const Offset(0, 200)]) {
        await tester.fling(find.byType(Scrollable), delta, 3500);
        await tester.pump();
        for (var frame = 0; frame < 30; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          offsets.add(controller.offset);
        }
      }
      trajectories.add(offsets);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    }
    for (var frame = 0; frame < trajectories.first.length; frame++) {
      expect(
        trajectories.last[frame],
        closeTo(trajectories.first[frame], 0.5),
        reason: 'The fling must not restart when new rows are measured.',
      );
    }
  });
}
