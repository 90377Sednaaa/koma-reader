import 'package:flutter/foundation.dart';

/// Fine-grained reactive state controller for the manga reader.
///
/// Isolates high-frequency reader state (page index, total pages, HUD chrome
/// visibility, zoom lock, and chapter loading status) behind dedicated
/// [ValueNotifier]s so HUD overlays and page counters rebuild independently
/// without triggering full-screen `setState` passes on the reader canvas.
class ReaderController {
  ReaderController({
    int initialPage = 0,
    int initialChapterIndex = 0,
    bool initialShowChrome = false,
  })  : currentPage = ValueNotifier<int>(initialPage),
        totalPages = ValueNotifier<int>(0),
        chapterIndex = ValueNotifier<int>(initialChapterIndex),
        showChrome = ValueNotifier<bool>(initialShowChrome),
        isZoomed = ValueNotifier<bool>(false),
        isLoading = ValueNotifier<bool>(false);

  final ValueNotifier<int> currentPage;
  final ValueNotifier<int> totalPages;
  final ValueNotifier<int> chapterIndex;
  final ValueNotifier<bool> showChrome;
  final ValueNotifier<bool> isZoomed;
  final ValueNotifier<bool> isLoading;

  void setPage(int page, {int? total}) {
    if (total != null && totalPages.value != total) {
      totalPages.value = total;
    }
    final clamped =
        totalPages.value > 0 ? page.clamp(0, totalPages.value - 1) : page;
    if (currentPage.value != clamped) {
      currentPage.value = clamped;
    }
  }

  void toggleChrome() => showChrome.value = !showChrome.value;

  void setChromeVisible(bool visible) {
    if (showChrome.value != visible) {
      showChrome.value = visible;
    }
  }

  void setZoomed(bool zoomed) {
    if (isZoomed.value != zoomed) {
      isZoomed.value = zoomed;
    }
  }

  void setLoading(bool loading) {
    if (isLoading.value != loading) {
      isLoading.value = loading;
    }
  }

  void setChapterIndex(int index) {
    if (chapterIndex.value != index) {
      chapterIndex.value = index;
    }
  }

  void dispose() {
    currentPage.dispose();
    totalPages.dispose();
    chapterIndex.dispose();
    showChrome.dispose();
    isZoomed.dispose();
    isLoading.dispose();
  }
}
