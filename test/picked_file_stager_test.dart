import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/picked_file_stager.dart';
import 'package:path/path.dart' as p;

void main() {
  test('reuses the stable file returned by the Android selector', () async {
    final sourceDirectory = await Directory.systemTemp.createTemp(
      'organessonium_picker_test_',
    );
    final source = File(p.join(sourceDirectory.path, 'selected image.jpg'));
    await source.writeAsBytes([1, 2, 3, 4, 5]);
    final selected = XFile(source.path, mimeType: 'image/jpeg');

    final staged = await const PickedFileStager().stage(selected);

    expect(staged.file.path, source.path);
    expect(staged.directory, isNull);
    expect(await staged.file.readAsBytes(), [1, 2, 3, 4, 5]);

    await staged.dispose();
    expect(await source.exists(), isTrue);
    await sourceDirectory.delete(recursive: true);
  });

  test('materializes picker bytes when no readable path exists', () async {
    final selected = XFile.fromData(
      Uint8List.fromList([6, 7, 8]),
      name: 'provider.bin',
    );

    final staged = await const PickedFileStager().stage(selected);

    expect(await staged.file.exists(), isTrue);
    expect(await staged.file.readAsBytes(), [6, 7, 8]);
    expect(staged.directory, isNotNull);

    final stagedDirectory = staged.directory!;
    await staged.dispose();
    expect(await stagedDirectory.exists(), isFalse);
  });
}
