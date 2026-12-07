import '../../../utils/camera_raw.dart';

/// Format inferred from an extension, with separate values for formats that
/// have different compatibility rules in the library.
enum FileFormat {
  folder,
  image,
  rawImage,
  wbmp,
  heif,
  video,
  avi,
  m4v,
  threeGp,
  pdf,
  text,
  archive,
  audio,
  unknown,
}

/// Classifies an extension without its leading dot, ignoring letter case.
FileFormat fileFormatForExtension(String extension) {
  final normalized = extension.toLowerCase();
  return switch (normalized) {
    final value when cameraRawMimeTypes.containsKey(value) =>
      FileFormat.rawImage,
    'jpg' || 'jpeg' || 'png' || 'gif' || 'bmp' || 'webp' => FileFormat.image,
    'wbmp' => FileFormat.wbmp,
    'heic' || 'heif' => FileFormat.heif,
    'mp4' || 'mov' || 'webm' || 'mkv' => FileFormat.video,
    'avi' => FileFormat.avi,
    'm4v' => FileFormat.m4v,
    '3gp' => FileFormat.threeGp,
    'pdf' => FileFormat.pdf,
    'md' ||
    'markdown' ||
    'txt' ||
    'json' ||
    'dart' ||
    'js' ||
    'css' ||
    'html' => FileFormat.text,
    'zip' || 'rar' || '7z' || 'tar' || 'gz' => FileFormat.archive,
    'mp3' || 'wav' || 'flac' || 'ogg' => FileFormat.audio,
    _ => FileFormat.unknown,
  };
}

/// The format and media signals used by library counts and thumbnails.
///
/// MIME and extension are independent signals. A conflicting entry can count
/// as both image and video. A folder never contributes either signal.
class FileClassification {
  const FileClassification._(this.format, this._mimeType);

  /// The extension-derived format, or [FileFormat.folder] for a folder.
  final FileFormat format;
  final String _mimeType;

  bool get _commonImage =>
      _mimeType.startsWith('image/') ||
      format == FileFormat.image ||
      format == FileFormat.rawImage;

  /// Whether the entry counts as an image in a live library summary.
  bool get isImage => _commonImage || format == FileFormat.wbmp;

  /// Whether the entry counts as an image in a generated folder serial.
  ///
  /// Existing serials recognize HEIF by extension. Live counts and thumbnail
  /// eligibility recognize WBMP instead. Both accept any image MIME.
  bool get isSerialImage => _commonImage || format == FileFormat.heif;

  /// Whether the entry has a video MIME or a recognized video extension.
  bool get isVideo =>
      _mimeType.startsWith('video/') ||
      switch (format) {
        FileFormat.video ||
        FileFormat.avi ||
        FileFormat.m4v ||
        FileFormat.threeGp => true,
        _ => false,
      };

  /// Whether the entry can request a library thumbnail.
  bool get supportsThumbnail => isImage || isVideo;
}

/// Classifies entry metadata without I/O or mutation.
///
/// Pass the extension without its leading dot. Case is ignored in both inputs.
/// Spaces are retained so callers can preserve their existing normalization.
FileClassification classifyFile({
  required String extension,
  String mimeType = '',
  bool isFolder = false,
}) => isFolder
    ? const FileClassification._(FileFormat.folder, '')
    : FileClassification._(
        fileFormatForExtension(extension),
        mimeType.toLowerCase(),
      );
