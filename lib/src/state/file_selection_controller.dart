import 'package:flutter/foundation.dart';

/// Owns the selected file IDs for a collection or the active shell tab.
class FileSelectionController extends ChangeNotifier {
  final Set<String> _selectedIds = <String>{};
  Set<String>? _snapshot;

  Set<String> get selectedIds => _snapshot ??= Set.unmodifiable(_selectedIds);
  int get count => _selectedIds.length;
  bool get active => _selectedIds.isNotEmpty;
  bool contains(String id) => _selectedIds.contains(id);

  @override
  void notifyListeners() {
    _snapshot = null;
    super.notifyListeners();
  }

  void selectOnly(String id) {
    if (_selectedIds.length == 1 && _selectedIds.contains(id)) {
      return;
    }
    _selectedIds
      ..clear()
      ..add(id);
    notifyListeners();
  }

  void toggle(String id) {
    if (!_selectedIds.remove(id)) {
      _selectedIds.add(id);
    }
    notifyListeners();
  }

  void selectAll(Iterable<String> ids) {
    final next = ids.toSet();
    if (setEquals(next, _selectedIds)) {
      return;
    }
    _selectedIds
      ..clear()
      ..addAll(next);
    notifyListeners();
  }

  /// Selects the inclusive range between two IDs in display order.
  ///
  /// If provided, [indexById] must describe the same snapshot as [orderedIds].
  void selectRange(
    List<String> orderedIds, {
    required String anchorId,
    required String targetId,
    Map<String, int>? indexById,
  }) {
    final anchorIndex = indexById == null
        ? orderedIds.indexOf(anchorId)
        : indexById[anchorId] ?? -1;
    final targetIndex = indexById == null
        ? orderedIds.indexOf(targetId)
        : indexById[targetId] ?? -1;
    if (anchorIndex < 0 || targetIndex < 0) {
      return;
    }
    final start = anchorIndex < targetIndex ? anchorIndex : targetIndex;
    final end = anchorIndex > targetIndex ? anchorIndex : targetIndex;
    selectAll(orderedIds.getRange(start, end + 1));
  }

  void retain(Iterable<String> ids) {
    final allowed = ids is Set<String> ? ids : ids.toSet();
    final before = _selectedIds.length;
    _selectedIds.removeWhere((id) => !allowed.contains(id));
    if (before != _selectedIds.length) {
      notifyListeners();
    }
  }

  void clear() {
    if (_selectedIds.isEmpty) {
      return;
    }
    _selectedIds.clear();
    notifyListeners();
  }
}
