import '../../models/chapter.dart';

/// Pure state holder for Mihon-style chapter multi-select on [MangaDetailScreen].
///
/// Kept free of Flutter imports so toggle, range-select, invert, and
/// select-all rules can be verified directly by fast unit tests.
class DetailSelectionController {
  final Set<String> _selectedIds = <String>{};
  Chapter? _lastSelected;

  Set<String> get selectedIds => _selectedIds;
  Chapter? get lastSelected => _lastSelected;
  bool get isSelecting => _selectedIds.isNotEmpty;
  int get count => _selectedIds.length;

  bool contains(String chapterId) => _selectedIds.contains(chapterId);

  void toggle(Chapter chapter) {
    if (_selectedIds.contains(chapter.id)) {
      _selectedIds.remove(chapter.id);
      if (_selectedIds.isEmpty) {
        _lastSelected = null;
      }
    } else {
      _selectedIds.add(chapter.id);
      _lastSelected = chapter;
    }
  }

  /// Selects every chapter inclusively between [lastSelected] and [target].
  /// Returns `true` when a multi-chapter range was applied, or `false` when it
  /// fell back to a single-item [toggle].
  bool selectRange(Chapter target, List<Chapter> chapters) {
    final anchor = _lastSelected;
    if (anchor == null || anchor == target) {
      toggle(target);
      return false;
    }
    final idxA = chapters.indexOf(anchor);
    final idxB = chapters.indexOf(target);
    if (idxA == -1 || idxB == -1) {
      toggle(target);
      return false;
    }
    final start = idxA < idxB ? idxA : idxB;
    final end = idxA < idxB ? idxB : idxA;
    for (var i = start; i <= end; i++) {
      _selectedIds.add(chapters[i].id);
    }
    _lastSelected = target;
    return true;
  }

  void invert(List<Chapter> chapters) {
    if (chapters.isEmpty) return;
    final inverted = <String>{
      for (final c in chapters)
        if (!_selectedIds.contains(c.id)) c.id,
    };
    _selectedIds
      ..clear()
      ..addAll(inverted);
    if (_selectedIds.isEmpty) {
      _lastSelected = null;
    }
  }

  void toggleAll(List<Chapter> chapters) {
    if (chapters.isEmpty) return;
    if (_selectedIds.length == chapters.length) {
      clear();
    } else {
      _selectedIds
        ..clear()
        ..addAll(chapters.map((c) => c.id));
    }
  }

  void clear() {
    _selectedIds.clear();
    _lastSelected = null;
  }
}
