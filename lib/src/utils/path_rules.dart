class PathRules {
  static String normalize(String? path) {
    if (path == null || path.trim().isEmpty) {
      return '/';
    }

    var normalized = path.replaceAll('\\', '/').trim();
    while (normalized.contains('//')) {
      normalized = normalized.replaceAll('//', '/');
    }
    if (!normalized.startsWith('/')) {
      normalized = '/$normalized';
    }
    if (normalized.length > 1 && normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  static String childPath({
    required String parentPath,
    required String childName,
  }) {
    final parent = normalize(parentPath);
    return normalize(parent == '/' ? '/$childName' : '$parent/$childName');
  }

  static String parentOf(String path) {
    final normalized = normalize(path);
    if (normalized == '/') {
      return '/';
    }
    final index = normalized.lastIndexOf('/');
    return index <= 0 ? '/' : normalized.substring(0, index);
  }

  static bool isInside(String candidate, String folderPath) {
    final child = normalize(candidate);
    final folder = normalize(folderPath);
    return child == folder || child.startsWith('$folder/');
  }

  static String cleanFileName(String name) {
    final cleaned = name
        .replaceAll(RegExp(r'[\x00-\x1F<>:"/\\|?*]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty ? 'arquivo' : cleaned;
  }

  static List<String> breadcrumbs(String path) {
    final normalized = normalize(path);
    if (normalized == '/') {
      return const [];
    }
    return normalized.split('/').where((part) => part.isNotEmpty).toList();
  }
}
