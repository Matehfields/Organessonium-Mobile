const organessoniumTrashFolderId = 'trash';
const organessoniumTrashPath = '/@trash';

class TrashMetadata {
  const TrashMetadata({
    required this.originalParentFolderId,
    required this.deletedAt,
  });

  final String originalParentFolderId;
  final DateTime deletedAt;

  Map<String, Object?> toJson() => {
    'originalParentFolderId': originalParentFolderId,
    'deletedAt': deletedAt.toUtc().toIso8601String(),
  };

  static TrashMetadata? fromJson(Object? value) {
    if (value is! Map) return null;
    final parent = value['originalParentFolderId']?.toString().trim() ?? '';
    final date = DateTime.tryParse(value['deletedAt']?.toString() ?? '');
    if (parent.isEmpty || date == null) return null;
    return TrashMetadata(
      originalParentFolderId: parent,
      deletedAt: date.toUtc(),
    );
  }
}
