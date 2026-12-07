import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/ui/widgets/empty_state.dart';

void main() {
  testWidgets('empty Transfers decodes its artwork at display size', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 2.75;
    tester.view.physicalSize = const Size(1080, 2400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const MaterialApp(
        home: IllustratedEmptyState(
          assetName: 'assets/images/empty_transfers.png',
          title: 'Nenhuma transferência',
          message: 'Seus envios e downloads aparecem aqui.',
        ),
      ),
    );

    final image = find.byType(Image);
    final provider = tester.widget<Image>(image).image;
    final configuration = createLocalImageConfiguration(tester.element(image));
    final decodedSize = await tester.runAsync(() async {
      final stream = provider.resolve(configuration);
      final result = Completer<Size>();
      final listener = ImageStreamListener((info, _) {
        result.complete(
          Size(info.image.width.toDouble(), info.image.height.toDouble()),
        );
        info.dispose();
      }, onError: result.completeError);
      stream.addListener(listener);
      try {
        return await result.future;
      } finally {
        stream.removeListener(listener);
      }
    });

    expect(decodedSize, const Size(605, 605));
    expect(tester.getSize(image), const Size(240, 220));
    expect(find.text('Nenhuma transferência'), findsOneWidget);
  });
}
