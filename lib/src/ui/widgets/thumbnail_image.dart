import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../services/preview_diagnostics.dart';
import '../../services/thumbnail_decode_queue.dart';

/// A versioned disk thumbnail decoded for its physical display size.
class ThumbnailImage extends FileImage {
  const ThumbnailImage(
    super.file, {
    required this.revision,
    required this.width,
    required this.height,
    this.maximumExtent = 768,
  });

  final Object revision;
  final int width;
  final int height;
  final int maximumExtent;

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: scale);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final cost = width * height > 256 * 256 ? 2 : 1;
    return ThumbnailDecodeQueue.shared.run(cost, () async {
      final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
      final diagnostics = PreviewDiagnostics.instance;
      diagnostics.event('decode.start');
      if (diagnostics.enabled) {
        diagnostics.event('decode.input_bytes', amount: buffer.length);
      }
      final codec = await decode(buffer, getTargetSize: _targetSize);
      return _ThumbnailCodec(codec, cost);
    });
  }

  ui.TargetImageSize _targetSize(int sourceWidth, int sourceHeight) {
    final cover = math.max(width / sourceWidth, height / sourceHeight);
    // Bound decoded pixels while preserving aspect ratio, including portraits.
    final pixelLimit = math.sqrt(
      maximumExtent * maximumExtent / (sourceWidth * sourceHeight),
    );
    final axisLimit = 2048 / math.max(sourceWidth, sourceHeight);
    final scale = math.min(
      math.min(1.0, cover),
      math.min(pixelLimit, axisLimit),
    );
    return ui.TargetImageSize(
      width: math.max(1, (sourceWidth * scale).floor()),
      height: math.max(1, (sourceHeight * scale).floor()),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ThumbnailImage &&
      super == other &&
      revision == other.revision &&
      width == other.width &&
      height == other.height &&
      maximumExtent == other.maximumExtent;

  @override
  int get hashCode =>
      Object.hash(super.hashCode, revision, width, height, maximumExtent);
}

class _ThumbnailCodec implements ui.Codec {
  _ThumbnailCodec(this._codec, this._cost);

  final ui.Codec _codec;
  final int _cost;
  bool _disposed = false;

  @override
  int get frameCount => _codec.frameCount;

  @override
  int get repetitionCount => _codec.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() =>
      ThumbnailDecodeQueue.shared.run(_cost, () async {
        if (_disposed) throw StateError('Thumbnail codec was released');
        final frame = await _codec.getNextFrame();
        final diagnostics = PreviewDiagnostics.instance;
        diagnostics.event('decode.frame');
        if (diagnostics.enabled) {
          diagnostics.event(
            'decode.output_bytes',
            amount: frame.image.width * frame.image.height * 4,
          );
        }
        return frame;
      });

  @override
  void dispose() {
    _disposed = true;
    _codec.dispose();
  }
}
