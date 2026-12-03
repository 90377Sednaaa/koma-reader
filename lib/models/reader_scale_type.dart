/// How pages are scaled and fitted to the viewport in the reader.
enum ReaderScaleType {
  fitScreen,
  fitWidth,
  fitHeight,
  originalSize,
}

extension ReaderScaleTypeLabel on ReaderScaleType {
  String get label => switch (this) {
        ReaderScaleType.fitScreen => 'Fit screen',
        ReaderScaleType.fitWidth => 'Fit width',
        ReaderScaleType.fitHeight => 'Fit height',
        ReaderScaleType.originalSize => 'Original size',
      };
}

ReaderScaleType readerScaleTypeFromName(String? name) {
  for (final type in ReaderScaleType.values) {
    if (type.name == name) return type;
  }
  return ReaderScaleType.fitScreen;
}
