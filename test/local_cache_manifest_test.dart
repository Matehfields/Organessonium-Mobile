import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/services/local_cache_manager.dart';

void main() {
  test(
    'cached bytes remain readable offline only for their verified version',
    () async {
      final directory = await Directory.systemTemp.createTemp('cache-content-');
      addTearDown(() => directory.delete(recursive: true));
      final source = await File(
        '${directory.path}/fixture.bin',
      ).writeAsBytes([1, 2, 3, 4]);
      final file = OrganessoniumFile(
        id: 'file-a',
        name: 'fixture.bin',
        threadId: 'pool',
        namesMessageId: 'metadata-a',
        path: '/',
        type: OrganessoniumEntryType.file,
        versionId: 'v1',
        sizeBytes: 4,
        uploadedAt: DateTime.utc(2026),
      );
      await LocalCacheManager().recordVerifiedFile(file, source.path);
      final reopened = LocalCacheManager();
      expect(await reopened.isValidCachedFile(file, source.path), isTrue);
      expect(
        await reopened.isValidCachedFile(
          file.copyWith(versionId: 'v2'),
          source.path,
        ),
        isFalse,
      );
      await source.writeAsBytes([1, 2]);
      expect(await reopened.isValidCachedFile(file, source.path), isFalse);
      await source.writeAsBytes([1, 2, 3, 5]);
      expect(await reopened.isValidCachedFile(file, source.path), isFalse);
    },
  );
}
