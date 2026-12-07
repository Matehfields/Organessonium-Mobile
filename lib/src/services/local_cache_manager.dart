import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/organessonium_file.dart';
import '../utils/path_rules.dart';

class LocalCacheManager {
  LocalCacheManager({this._accountScope});

  static const _downloadsChannel = MethodChannel('organessonium/downloads');
  final String Function()? _accountScope;

  Directory? _filesDirectory;
  Directory? _thumbsDirectory;
  Directory? _offlineFilesDirectory;
  Directory? _offlineThumbsDirectory;
  Future<void> _androidExportQueue = Future<void>.value();

  Future<Directory> get filesDirectory async {
    if (_filesDirectory != null) {
      return _filesDirectory!;
    }
    final base = await getApplicationDocumentsDirectory();
    return _filesDirectory = await Directory(
      p.join(base.path, 'OrganessoniumCache'),
    ).create(recursive: true);
  }

  Future<Directory> get thumbsDirectory async {
    if (_thumbsDirectory != null) {
      return _thumbsDirectory!;
    }
    final base = await getApplicationSupportDirectory();
    return _thumbsDirectory = await Directory(
      p.join(base.path, 'Thumbnails'),
    ).create(recursive: true);
  }

  Future<Directory> get offlineFilesDirectory async {
    if (_offlineFilesDirectory != null) {
      return _offlineFilesDirectory!;
    }
    final base = await getApplicationDocumentsDirectory();
    return _offlineFilesDirectory = await Directory(
      p.join(base.path, 'OrganessoniumOffline', 'Files'),
    ).create(recursive: true);
  }

  Future<Directory> get offlineThumbsDirectory async {
    if (_offlineThumbsDirectory != null) {
      return _offlineThumbsDirectory!;
    }
    final base = await getApplicationDocumentsDirectory();
    return _offlineThumbsDirectory = await Directory(
      p.join(base.path, 'OrganessoniumOffline', 'Thumbnails'),
    ).create(recursive: true);
  }

  Future<String> filePathFor(OrganessoniumFile file) async {
    final dir = await filesDirectory;
    final safeName = PathRules.cleanFileName(file.name);
    final prefix = file.payloadCacheKey;
    return p.join(dir.path, '${_safeToken(prefix)}_$safeName');
  }

  Future<String> videoPreviewPathFor(OrganessoniumFile file) async {
    final dir = await filesDirectory;
    final safeName = PathRules.cleanFileName(file.name);
    final baseName = p.basenameWithoutExtension(safeName);
    final prefix = file.payloadCacheKey;
    return p.join(dir.path, '${_safeToken(prefix)}_${baseName}_480p.mp4');
  }

  Future<String> rawPreviewPathFor(OrganessoniumFile file) async {
    final dir = await filesDirectory;
    return p.join(dir.path, '${_safeToken(file.payloadCacheKey)}_raw.jpg');
  }

  Future<bool> hasCachedFile(OrganessoniumFile file) async {
    final path = file.cacheLocalPath.isNotEmpty
        ? file.cacheLocalPath
        : await filePathFor(file);
    return isValidCachedFile(file, path);
  }

  static File _contentManifest(String path) => File('$path.content.json');

  Future<bool> isValidCachedFile(OrganessoniumFile file, String path) async {
    final scope = _accountScope?.call() ?? '';
    try {
      final source = File(path);
      final stat = await source.stat();
      if (stat.type != FileSystemEntityType.file) return false;
      if (file.threadId.startsWith('mock_')) return true;
      final sidecar = _contentManifest(path);
      final describedHash = file.checksums?.sha256;
      if (await sidecar.exists()) {
        final manifest = jsonDecode(await sidecar.readAsString());
        if (manifest is! Map ||
            (manifest['accountScope'] ?? '') != scope ||
            manifest['fileId'] != file.id ||
            manifest['threadId'] != file.threadId ||
            jsonEncode(manifest['encryption']) !=
                jsonEncode(file.encryption.toJson()) ||
            (file.versionId.isNotEmpty &&
                manifest['versionId'] != file.versionId) ||
            (file.hasPayloadChunks &&
                manifest['versionIdentity'] != file.versionIdentity) ||
            manifest['sizeBytes'] != stat.size ||
            (file.sizeBytes > 0 && file.sizeBytes != stat.size) ||
            (describedHash != null && manifest['sha256'] != describedHash)) {
          return false;
        }
        final hash = (await sha256.bind(source.openRead()).first).toString();
        return hash == manifest['sha256'] &&
            scope == (_accountScope?.call() ?? '');
      }
      if (stat.size != file.sizeBytes) return false;
      if (describedHash != null) {
        return (await sha256.bind(source.openRead()).first).toString() ==
            describedHash;
      }
      // Old offline/export caches may only have a committed catalog path.
      return file.cacheLocalPath == path && file.hasPayloadChunks;
    } on FileSystemException {
      return false;
    } on FormatException {
      return false;
    }
  }

  /// Records the identity of bytes installed by the authenticated downloader.
  Future<void> recordVerifiedFile(
    OrganessoniumFile file,
    String path, {
    bool verifiedByTransport = false,
  }) async {
    final scope = _accountScope?.call() ?? '';
    final source = File(path);
    final length = await source.length();
    final expectedHash = file.checksums?.sha256;
    if (length != file.sizeBytes &&
        (file.sizeBytes > 0 || expectedHash != null)) {
      throw const FormatException('Verified content length changed');
    }
    final hash =
        (verifiedByTransport ? expectedHash : null) ??
        (await sha256.bind(source.openRead()).first).toString();
    if (expectedHash != null && hash != expectedHash) {
      throw const FormatException('Verified content checksum changed');
    }
    final manifest = _contentManifest(path);
    final temporary = File('${manifest.path}.${const Uuid().v4()}.tmp');
    try {
      await temporary.writeAsString(
        jsonEncode({
          'fileId': file.id,
          'accountScope': scope,
          'versionId': file.versionId,
          'versionIdentity': file.versionIdentity,
          'threadId': file.threadId,
          'encryption': file.encryption.toJson(),
          'sizeBytes': length,
          'sha256': hash,
        }),
        flush: true,
      );
      await temporary.rename(manifest.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<bool> isManagedCachePath(String filePath) async {
    if (filePath.trim().isEmpty) {
      return false;
    }
    final root = await filesDirectory;
    final normalizedRoot = p.normalize(root.path);
    final normalizedPath = p.normalize(filePath);
    return p.isWithin(normalizedRoot, normalizedPath) ||
        p.equals(p.dirname(normalizedPath), normalizedRoot);
  }

  Future<bool> isManagedThumbnailPath(String filePath) async {
    if (filePath.trim().isEmpty) {
      return false;
    }
    final root = await thumbsDirectory;
    final normalizedRoot = p.normalize(root.path);
    final normalizedPath = p.normalize(filePath);
    return p.isWithin(normalizedRoot, normalizedPath) ||
        p.equals(p.dirname(normalizedPath), normalizedRoot);
  }

  Future<bool> isOfflinePath(String filePath) async {
    if (filePath.trim().isEmpty) {
      return false;
    }
    final roots = [await offlineFilesDirectory, await offlineThumbsDirectory];
    final normalizedPath = p.normalize(filePath);
    return roots.any((root) {
      final normalizedRoot = p.normalize(root.path);
      return p.isWithin(normalizedRoot, normalizedPath) ||
          p.equals(p.dirname(normalizedPath), normalizedRoot);
    });
  }

  Future<bool> deleteManagedCacheFile(String filePath) async {
    if (!await isManagedCachePath(filePath)) {
      return false;
    }
    final file = File(filePath);
    if (await file.exists()) {
      await file.delete();
      final manifest = _contentManifest(filePath);
      if (await manifest.exists()) await manifest.delete();
      return true;
    }
    return false;
  }

  Future<void> clearManagedCache() async {
    final dir = await filesDirectory;
    if (!await dir.exists()) {
      return;
    }
    await for (final entity in dir.list()) {
      try {
        if (entity is File) {
          await entity.delete();
        } else if (entity is Directory) {
          await entity.delete(recursive: true);
        }
      } catch (_) {
        // Cache cleanup is opportunistic; active files will be retried later.
      }
    }
  }

  Future<void> clearThumbnailCache() async {
    final dir = await thumbsDirectory;
    if (!await dir.exists()) {
      return;
    }
    await for (final entity in dir.list()) {
      try {
        if (entity is File) {
          await entity.delete();
        } else if (entity is Directory) {
          await entity.delete(recursive: true);
        }
      } catch (_) {
        // Thumbnail cleanup is best-effort because previews may still be open.
      }
    }
  }

  Future<int> cacheSizeBytes() async {
    final roots = [await filesDirectory, await thumbsDirectory];
    var total = 0;
    for (final root in roots) {
      total += await _directorySize(root);
    }
    return total;
  }

  Future<String> thumbnailPathFor(OrganessoniumFile file) async {
    final preview = file.previewMessageId.trim();
    if (preview.isEmpty || file.isHistoricalVersion) {
      return previousThumbnailPathFor(file);
    }
    // Folder serials know the thumbnail message before the full version hash.
    final identity = jsonEncode([
      _accountScope?.call() ?? '',
      file.id,
      file.threadId,
      preview,
      file.encryption.toJson(),
    ]);
    final digest = sha256.convert(utf8.encode(identity));
    return p.join((await thumbsDirectory).path, 'thumbnail_$digest.jpg');
  }

  Future<String> previousThumbnailPathFor(OrganessoniumFile file) async {
    final dir = await thumbsDirectory;
    final fileToken = _safeToken(
      file.versionId.isEmpty ? file.id : file.payloadCacheKey,
    );
    final previewToken = file.previewMessageId.trim().isEmpty
        ? ''
        : '_${_safeToken(file.previewMessageId)}';
    return p.join(dir.path, '$fileToken$previewToken.jpg');
  }

  Future<String> offlineFilePathFor(OrganessoniumFile file) async {
    final dir = await offlineFilesDirectory;
    final safeName = PathRules.cleanFileName(file.name);
    return p.join(dir.path, '${_safeToken(file.id)}_$safeName');
  }

  Future<String> offlineThumbnailPathFor(OrganessoniumFile file) async {
    final dir = await offlineThumbsDirectory;
    return p.join(dir.path, '${_safeToken(file.id)}.jpg');
  }

  Future<String> persistOfflineFile(
    OrganessoniumFile file,
    String sourcePath,
  ) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Offline source file not found.', sourcePath);
    }
    final targetPath = await offlineFilePathFor(file);
    if (!p.equals(p.normalize(source.path), p.normalize(targetPath))) {
      final temporary = '$targetPath.${const Uuid().v4()}.tmp';
      try {
        final staged = await source.copy(temporary);
        await recordVerifiedFile(file, staged.path);
        await staged.rename(targetPath);
        await _contentManifest(
          temporary,
        ).rename(_contentManifest(targetPath).path);
      } finally {
        for (final artifact in [File(temporary), _contentManifest(temporary)]) {
          if (await artifact.exists()) await artifact.delete();
        }
      }
    }
    return targetPath;
  }

  Future<String> persistOfflineThumbnail(
    OrganessoniumFile file,
    String sourcePath,
  ) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Offline thumbnail not found.', sourcePath);
    }
    final targetPath = await offlineThumbnailPathFor(file);
    if (!p.equals(p.normalize(source.path), p.normalize(targetPath))) {
      await source.copy(targetPath);
    }
    return targetPath;
  }

  Future<void> deleteOfflineCopies(OrganessoniumFile file) async {
    final original = await offlineFilePathFor(file);
    final paths = [
      original,
      _contentManifest(original).path,
      await offlineThumbnailPathFor(file),
    ];
    for (final path in paths) {
      final target = File(path);
      if (await target.exists()) {
        await target.delete();
      }
    }
  }

  Future<String> exportToDownloads(
    OrganessoniumFile file,
    String sourcePath, {
    String relativeDirectory = '',
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Arquivo baixado não encontrado.', sourcePath);
    }

    return _exportSourceToDownloads(
      source,
      fileName: PathRules.cleanFileName(file.name),
      mimeType: file.mimeType.isEmpty
          ? 'application/octet-stream'
          : file.mimeType,
      relativeDirectory: _cleanRelativeDirectory(relativeDirectory),
    );
  }

  Future<String> exportBytesToDownloads({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError('Exported bytes cannot be empty.', 'bytes');
    }

    final safeName = PathRules.cleanFileName(fileName);
    final temporaryDirectory = await Directory.systemTemp.createTemp(
      'organessonium_export_',
    );
    final source = File(p.join(temporaryDirectory.path, safeName));
    try {
      await source.writeAsBytes(bytes, flush: true);
      return await _exportSourceToDownloads(
        source,
        fileName: safeName,
        mimeType: mimeType,
      );
    } finally {
      try {
        if (await temporaryDirectory.exists()) {
          await temporaryDirectory.delete(recursive: true);
        }
      } catch (_) {
        // Temporary export cleanup is best effort.
      }
    }
  }

  Future<String> _exportSourceToDownloads(
    File source, {
    required String fileName,
    required String mimeType,
    String relativeDirectory = '',
  }) async {
    if (Platform.isAndroid) {
      return _serializeAndroidExport(() async {
        final exported = await _downloadsChannel
            .invokeMethod<String>('saveToDownloads', {
              'sourcePath': source.path,
              'fileName': fileName,
              'mimeType': mimeType,
              'relativePath': relativeDirectory,
            });
        if (exported == null || exported.isEmpty) {
          throw PlatformException(
            code: 'download_export_failed',
            message: 'O Android não informou o destino do arquivo.',
          );
        }
        return exported;
      });
    }

    final downloads = await getDownloadsDirectory();
    final base = downloads ?? await getApplicationDocumentsDirectory();
    var targetDirectoryPath = p.join(base.path, 'Organessonium');
    for (final segment in _relativeDirectorySegments(relativeDirectory)) {
      targetDirectoryPath = p.join(targetDirectoryPath, segment);
    }
    final targetDir = await Directory(
      targetDirectoryPath,
    ).create(recursive: true);
    final target = await _availableFile(targetDir, fileName);
    if (p.equals(source.path, target.path)) {
      return target.path;
    }
    await source.copy(target.path);
    return target.path;
  }

  Future<T> _serializeAndroidExport<T>(Future<T> Function() operation) {
    final result = _androidExportQueue.then((_) => operation());
    _androidExportQueue = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  String _cleanRelativeDirectory(String value) {
    return _relativeDirectorySegments(value).join('/');
  }

  List<String> _relativeDirectorySegments(String value) {
    final segments = value.replaceAll('\\', '/').split('/');
    return [
      for (final segment in segments)
        if (segment.trim().isNotEmpty &&
            segment.trim() != '.' &&
            segment.trim() != '..')
          PathRules.cleanFileName(segment),
    ];
  }

  Future<File> _availableFile(Directory directory, String fileName) async {
    final extension = p.extension(fileName);
    final baseName = extension.isEmpty
        ? fileName
        : fileName.substring(0, fileName.length - extension.length);
    var candidate = File(p.join(directory.path, fileName));
    var index = 1;
    while (await candidate.exists()) {
      candidate = File(p.join(directory.path, '$baseName ($index)$extension'));
      index++;
    }
    return candidate;
  }

  String _safeToken(String value) {
    return value.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  Future<int> _directorySize(Directory directory) async {
    if (!await directory.exists()) {
      return 0;
    }
    var total = 0;
    await for (final entity in directory.list(recursive: true)) {
      try {
        if (entity is File) {
          total += await entity.length();
        }
      } catch (_) {
        // Cache size is informational; skip files currently being written.
      }
    }
    return total;
  }
}
