import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:organessonium/src/features/library/domain/file_classification.dart';
import 'package:organessonium/src/features/library/domain/library_storage_summary.dart';
import 'package:organessonium/src/models/folder_serial.dart';
import 'package:organessonium/src/models/organessonium_file.dart';
import 'package:organessonium/src/ui/widgets/file_icons.dart';

void main() {
  test('classifies extension, MIME and folders without losing conflicts', () {
    final conflict = classifyFile(extension: 'JpG', mimeType: 'VIDEO/MP4');
    expect(conflict.format, FileFormat.image);
    expect(conflict.isImage, isTrue);
    expect(conflict.isVideo, isTrue);

    final raw = classifyFile(
      extension: 'CR2',
      mimeType: 'application/octet-stream',
    );
    expect(raw.format, FileFormat.rawImage);
    expect(raw.isImage, isTrue);
    expect(raw.isSerialImage, isTrue);
    expect(raw.supportsThumbnail, isTrue);

    final mimeOnly = classifyFile(extension: '', mimeType: 'IMAGE/PNG');
    expect(mimeOnly.format, FileFormat.unknown);
    expect(mimeOnly.isImage, isTrue);
    expect(mimeOnly.supportsThumbnail, isTrue);
    expect(classifyFile(extension: '').supportsThumbnail, isFalse);

    final folder = classifyFile(
      extension: 'PNG',
      mimeType: 'video/mp4',
      isFolder: true,
    );
    expect(folder.format, FileFormat.folder);
    expect(folder.isSerialImage, isFalse);
    expect(folder.supportsThumbnail, isFalse);
  });

  test('keeps the legacy icon for each extension category', () {
    expect(iconForFile(_file('camera.CR2')).icon, Icons.image_outlined);
    expect(
      iconForFile(_file('document.PDF')).icon,
      Icons.picture_as_pdf_outlined,
    );
    expect(
      iconForFile(_file('video.MKV', mime: 'image/png')).icon,
      Icons.video_file_outlined,
    );
    for (final name in [
      'image.WBMP',
      'image.HEIC',
      'video.AVI',
      'video.M4V',
      'video.3GP',
      'image',
    ]) {
      final file = _file(name, mime: 'image/png');
      expect(iconForFile(file).icon, Icons.insert_drive_file_outlined);
    }
    final folder = _file(
      'folder.jpg',
      isFolder: true,
    ).copyWith(folderColor: '#8AB4F8');
    expect(iconForFile(folder).icon, Icons.folder);
    expect(iconForFile(folder).color, const Color(0xFF8AB4F8));
  });

  test('preserves flat totals, incremental identity and historical bytes', () {
    final history = _file('older.JPG', bytes: 7);
    final image = _file(
      'photo.JPG',
      bytes: 11,
      mime: 'video/mp4',
    ).copyWith(previousVersions: [history]);
    final zero = _file('camera.CR2').copyWith(previousVersions: [history]);
    final noExtension = _file('untitled', bytes: 5, mime: 'VIDEO/WEBM');
    final folder = _file('photos.png', bytes: 99, isFolder: true);
    final entries = [image, zero, noExtension, folder, image];

    final flat = LibraryStorageSummary.fromFiles(entries);
    expect(flat.totalItems, 5);
    expect(flat.fileCount, 4);
    expect(flat.folderCount, 1);
    expect(flat.imageCount, 3);
    expect(flat.videoCount, 3);
    expect(flat.totalBytes, 41);
    expect(_types(flat), [('jpg', 2), ('', 1), ('cr2', 1)]);

    final accumulator = LibrarySummaryAccumulator();
    expect(entries.map(accumulator.add).toList(), [
      true,
      true,
      true,
      true,
      false,
    ]);
    final incremental = accumulator.toSummary();
    expect(incremental.totalItems, 4);
    expect(incremental.fileCount, 3);
    expect(incremental.folderCount, 1);
    expect(incremental.imageCount, 2);
    expect(incremental.videoCount, 2);
    expect(incremental.totalBytes, 23);
    expect(_types(incremental), [('', 1), ('cr2', 1), ('jpg', 1)]);
  });

  test('preserves the live and serial rules for legacy image extensions', () {
    final wbmp = _file('image.WBMP');
    final heif = _file('image.HEIC');
    final padded = _file('image.PNG ');
    final live = LibraryStorageSummary.fromFiles([wbmp, heif, padded]);
    expect(live.imageCount, 2);
    expect(_types(live), [('heic', 1), ('png', 1), ('wbmp', 1)]);

    final aggregate = aggregateSerialEntries([wbmp, heif, padded]);
    expect(aggregate.imageCount, 1);
    expect(aggregate.typeCounts, {'wbmp': 1, 'heic': 1, 'png ': 1});
    final restored = LibraryStorageSummary.fromSerialAggregate(aggregate);
    expect(restored.imageCount, aggregate.imageCount);
    expect(_types(restored), [('heic', 1), ('png ', 1), ('wbmp', 1)]);
  });

  test('replaces direct totals and adds or removes a subtree', () {
    final folder = _file('photos', isFolder: true);
    final nestedImage = _file('photo.JPG', bytes: 8);
    final nested = aggregateSerialEntries([nestedImage]);
    final oldVideo = _file('movie.MKV', bytes: 12);
    final newImage = _file('cover.PNG', bytes: 17);
    final initial = LibraryStorageSummary.fromFiles([
      folder,
      nestedImage,
      oldVideo,
    ]);
    final replaced = initial.replacingFolderChildren(
      _serial([folder, oldVideo]),
      _serial([folder, newImage]),
    );
    expect(replaced.totalItems, 3);
    expect(replaced.folderCount, 1);
    expect(replaced.totalBytes, 25);
    expect(replaced.imageCount, 2);
    expect(replaced.videoCount, 0);
    expect(_types(replaced), [('jpg', 1), ('png', 1)]);

    final removed = replaced.adjustingSubtree(folder, nested, add: false);
    expect(removed.totalItems, 1);
    expect(removed.folderCount, 0);
    expect(removed.totalBytes, 17);
    expect(_types(removed), [('png', 1)]);
    final added = removed.adjustingSubtree(folder, nested, add: true);
    expect(added.totalItems, replaced.totalItems);
    expect(added.totalBytes, replaced.totalBytes);
    expect(_types(added), _types(replaced));
  });
}

OrganessoniumFile _file(
  String name, {
  String mime = '',
  int bytes = 0,
  bool isFolder = false,
}) => OrganessoniumFile(
  id: name,
  name: name,
  threadId: '',
  namesMessageId: '',
  path: '/',
  type: isFolder ? OrganessoniumEntryType.folder : OrganessoniumEntryType.file,
  sizeBytes: bytes,
  mimeType: mime,
  uploadedAt: DateTime.utc(2026),
);

FolderSerial _serial(List<OrganessoniumFile> files) => FolderSerial(
  folderId: 'root',
  parentFolderId: 'root',
  folderName: 'root',
  generatedAt: DateTime.utc(2026),
  aggregate: FolderSerialAggregate.empty,
  children: files.map(FolderSerialEntry.fromFile).toList(),
);

List<(String, int)> _types(LibraryStorageSummary summary) => [
  for (final type in summary.typeCounts) (type.extension, type.count),
];
