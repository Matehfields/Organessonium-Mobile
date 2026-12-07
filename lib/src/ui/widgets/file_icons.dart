import 'package:flutter/material.dart';

import '../../features/library/domain/file_classification.dart';
import '../../models/organessonium_file.dart';
import '../../theme/app_theme.dart';

class FileIconData {
  const FileIconData(this.icon, this.color);

  final IconData icon;
  final Color color;
}

FileIconData iconForFile(OrganessoniumFile file) {
  if (file.isFolder) {
    return FileIconData(Icons.folder, _folderColor(file.folderColor));
  }
  return switch (fileFormatForExtension(file.extension)) {
    FileFormat.image || FileFormat.rawImage => const FileIconData(
      Icons.image_outlined,
      Color(0xFFF28B82),
    ),
    FileFormat.pdf => const FileIconData(
      Icons.picture_as_pdf_outlined,
      Color(0xFFFF7A7A),
    ),
    FileFormat.text => const FileIconData(Icons.code, Color(0xFF6EE7B7)),
    FileFormat.archive => const FileIconData(
      Icons.folder_zip_outlined,
      Color(0xFFF4C96B),
    ),
    FileFormat.audio => const FileIconData(
      Icons.audio_file_outlined,
      Color(0xFFA5D6A7),
    ),
    FileFormat.video => const FileIconData(
      Icons.video_file_outlined,
      Color(0xFFCE93D8),
    ),
    _ => const FileIconData(Icons.insert_drive_file_outlined, AppColors.soft),
  };
}

Color _folderColor(String value) {
  final normalizedValue = value.trim().toUpperCase();
  if (normalizedValue.isEmpty) {
    return const Color(0xFFC4C7C5);
  }
  return _colorFromHex(normalizedValue);
}

Color _colorFromHex(String value) {
  final normalized = value.replaceFirst('#', '');
  final parsed = int.tryParse(normalized, radix: 16);
  if (parsed == null) {
    return const Color(0xFFC4C7C5);
  }
  return Color(0xFF000000 | parsed);
}
