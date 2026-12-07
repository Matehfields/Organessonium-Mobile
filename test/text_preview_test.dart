import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/services/preview_service.dart';

void main() {
  test(
    'large text preview keeps complete UTF-8 characters at the limit',
    () async {
      final directory = await Directory.systemTemp.createTemp('text-preview-');
      addTearDown(() => directory.delete(recursive: true));
      final prefix = 'a' * (PreviewService.maxTextPreviewBytes - 2) + 'é';
      final source = File('${directory.path}/fixture.txt');
      await source.writeAsBytes(utf8.encode('${prefix.substring(1)}🙂suffix'));
      final preview = await PreviewService.readTextPreview(source.path);
      expect(preview.truncated, isTrue);
      expect(preview.text, prefix.substring(1));
    },
  );
}
