import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../utils/camera_raw.dart';
import '../utils/path_rules.dart';

class MediaPreviewGenerator {
  static const _channel = MethodChannel('organessonium/media_preview');
  static const _uuid = Uuid();
  static final _videoProgress = <String, void Function(double)>{};
  static bool _progressHandlerInstalled = false;

  Future<File?> createThumbnail(File file, {int targetSize = 200}) async {
    final extension = p
        .extension(file.path)
        .replaceFirst('.', '')
        .toLowerCase();
    final mime = lookupMimeType(file.path)?.toLowerCase() ?? '';
    final tempDir = await getTemporaryDirectory();
    final baseName = p.basenameWithoutExtension(file.path);
    final safeBase = PathRules.cleanFileName(baseName).replaceAll('.', '_');

    if (mime.startsWith('image/') ||
        _imageExtensions.contains(extension) ||
        cameraRawMimeTypes.containsKey(extension)) {
      return writeImageThumbnail(
        source: file,
        target: File(
          p.join(
            tempDir.path,
            'organessonium_preview_${safeBase}_${_uuid.v4()}.png',
          ),
        ),
        targetSize: targetSize,
      );
    }
    if (mime.startsWith('video/') || _videoExtensions.contains(extension)) {
      final targetPath = p.join(
        tempDir.path,
        'organessonium_preview_${safeBase}_${_uuid.v4()}.jpg',
      );
      final path = await _channel.invokeMethod<String>('videoFrame', {
        'sourcePath': file.path,
        'targetPath': targetPath,
        'maxWidth': targetSize,
        'quality': 68,
      });
      return path == null ? null : File(path);
    }
    return null;
  }

  Future<File?> createVideoPreview480p(
    File file, {
    void Function(double progress)? onProgress,
  }) async {
    final extension = p
        .extension(file.path)
        .replaceFirst('.', '')
        .toLowerCase();
    final mime = lookupMimeType(file.path)?.toLowerCase() ?? '';
    if (!mime.startsWith('video/') && !_videoExtensions.contains(extension)) {
      return null;
    }

    final tempDir = await getTemporaryDirectory();
    final baseName = p.basenameWithoutExtension(file.path);
    final safeBase = PathRules.cleanFileName(baseName).replaceAll('.', '_');
    final targetPath = p.join(
      tempDir.path,
      'organessonium_video_480p_${safeBase}_${_uuid.v4()}.mp4',
    );
    if (!_progressHandlerInstalled) {
      _channel.setMethodCallHandler((call) async {
        if (call.method != 'videoPreviewProgress') return;
        final arguments = Map<Object?, Object?>.from(call.arguments as Map);
        final value = arguments['progress'];
        if (value is num) {
          _videoProgress[arguments['targetPath']]?.call(
            (value / 100).clamp(0, 1).toDouble(),
          );
        }
      });
      _progressHandlerInstalled = true;
    }
    if (onProgress != null) _videoProgress[targetPath] = onProgress;
    try {
      final path = await _channel.invokeMethod<String>('videoPreview480p', {
        'sourcePath': file.path,
        'targetPath': targetPath,
        'maxHeight': 480,
      });
      if (path != null) onProgress?.call(1);
      return path == null ? null : File(path);
    } finally {
      _videoProgress.remove(targetPath);
    }
  }

  Future<File?> writeImageThumbnail({
    required File source,
    required File target,
    int targetSize = 200,
  }) async {
    if (!await source.exists()) {
      return null;
    }
    final extension = p
        .extension(source.path)
        .toLowerCase()
        .replaceFirst('.', '');
    final ui.ImmutableBuffer buffer;
    if (cameraRawMimeTypes.containsKey(extension)) {
      final preview = await _readRawJpeg(source);
      if (preview == null) return null;
      buffer = await ui.ImmutableBuffer.fromUint8List(preview);
    } else {
      buffer = await ui.ImmutableBuffer.fromFilePath(source.path);
    }
    // The codec factory takes ownership of the buffer and disposes it.
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (width, height) {
        if (width <= targetSize || height <= targetSize) {
          return const ui.TargetImageSize();
        }
        return width <= height
            ? ui.TargetImageSize(width: targetSize)
            : ui.TargetImageSize(height: targetSize);
      },
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final imageBytes = await image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (imageBytes == null) return null;
        await target.parent.create(recursive: true);
        await target.writeAsBytes(
          imageBytes.buffer.asUint8List(
            imageBytes.offsetInBytes,
            imageBytes.lengthInBytes,
          ),
          flush: true,
        );
        return target;
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<File?> writeRawPreview({
    required File source,
    required File target,
  }) async {
    final preview = await _readRawJpeg(source);
    if (preview == null) return null;
    await target.parent.create(recursive: true);
    final temporary = File('${target.path}.${_uuid.v4()}.part');
    try {
      await temporary.writeAsBytes(preview);
      return await temporary.rename(target.path);
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<Uint8List?> _readRawJpeg(File source) async {
    if (!Platform.isAndroid) return null;
    return _channel.invokeMethod<Uint8List>('rawJpeg', {
      'sourcePath': source.path,
    });
  }
}

const _imageExtensions = {'jpg', 'jpeg', 'png', 'gif', 'bmp', 'webp', 'wbmp'};
const _videoExtensions = {'mp4', 'm4v', 'mov', 'webm', 'mkv', 'avi', '3gp'};
