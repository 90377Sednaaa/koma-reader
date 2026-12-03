/// How horizontal (paged) reading modes display wide double-page spreads
/// (images whose width/height ratio is >= 1.15).
enum ReaderSpreadMode {
  /// Show spreads as standard fitted pages without special alignment or splitting.
  off,

  /// Auto-fit wide spreads to viewport height and start at the reading edge
  /// (right edge in RTL, left edge in LTR) so you can smoothly pan across.
  smartPan,

  /// Slice wide spreads into two sequential half-pages in reading order.
  splitHalves;

  String get label => switch (this) {
        ReaderSpreadMode.off => 'Off',
        ReaderSpreadMode.smartPan => 'Smart Pan',
        ReaderSpreadMode.splitHalves => 'Split Halves',
      };
}

ReaderSpreadMode readerSpreadModeFromName(String? name) {
  for (final mode in ReaderSpreadMode.values) {
    if (mode.name == name) return mode;
  }
  return ReaderSpreadMode.smartPan;
}
