/// One "a chapter reached completed state" occurrence, published by
/// [BookmarkProvider] for tracker integrations.
///
/// Carries everything the sync engine needs without leaking provider
/// internals; [chapterNumber] is null when the label carried no usable
/// number and no explicit number was supplied.
library;

class BookmarkProgressEvent {
  const BookmarkProgressEvent({
    required this.key,
    required this.sourceId,
    required this.sourceKey,
    required this.chapterId,
    required this.chapterLabel,
    required this.chapterIndex,
    required this.chapterNumber,
    required this.at,
  });

  final String key;
  final String sourceId;
  final String sourceKey;
  final String chapterId;
  final String chapterLabel;
  final int chapterIndex;
  final double? chapterNumber;
  final DateTime at;

  @override
  String toString() =>
      'BookmarkProgressEvent($key ch $chapterNumber via $sourceId)';
}
