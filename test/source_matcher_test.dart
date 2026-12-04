// test/source_matcher_test.dart
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/source_matcher.dart';

class _MockSource extends ChapterSource {
  _MockSource({
    required this.id,
    required this.name,
    required this.keyPrefix,
    this.entries = const [],
    this.throws = false,
  });

  @override
  final String id;
  @override
  final String name;
  @override
  final String keyPrefix;
  final List<SourceEntry> entries;
  final bool throws;

  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(String q,
      {Map<String, dynamic> extraParams = const {}}) async {
    if (throws) throw StateError('source is down');
    return entries;
  }

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry e) async => const [];

  @override
  Future<List<String>> pages(Chapter c) async => const [];
}

const _onePiece = SourceEntry(
  sourceId: 'source_alpha',
  key: '/manga/one-piece',
  title: 'One Piece',
  coverUrl: 'https://covers/op.jpg',
);

Bookmark _stub() => Bookmark(
      key: 'mhn9ix%2Fseries%2Fone-piece',
      title: 'One Piece',
      coverUrl: 'https://covers/old.jpg',
      sourceId: 'mihon_12345',
      sourceKey: '/series/one-piece',
      lastChapterLabel: 'Ch. 1112',
      lastChapterIndex: 3,
      page: 7,
      totalPages: 19,
      chapterCount: 1112,
      completedChapterIds: const ['/ch/1', '/ch/2'],
      categories: const ['Reading'],
      status: 'reading',
      updatedAt: DateTime.utc(2026, 10, 23),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('normalize folds case and punctuation', () {
    expect(SourceMatcher.normalize('One Piece!'), 'onepiece');
    expect(SourceMatcher.normalize('one  piece'), 'onepiece');
  });

  test('searchAll ranks exact matches above partial ones', () async {
    final partial = _MockSource(
      id: 's2',
      name: 'Partial',
      keyPrefix: 'p',
      entries: const [
        SourceEntry(
          sourceId: 's2',
          key: '/x',
          title: 'One Piece Film Red',
          coverUrl: '',
        ),
      ],
    );
    final exact = _MockSource(
      id: 's1',
      name: 'Exact',
      keyPrefix: 'e',
      entries: const [_onePiece],
    );
    // Listed second on purpose: order in the result must come from match
    // quality, not from source order.
    final matcher = SourceMatcher(sources: [partial, exact]);

    final matches = await matcher.searchAll('One Piece');
    expect(matches, hasLength(2));
    expect(matches.first.entry.title, 'One Piece');
    expect(matches.first.sourceName, 'Exact');
    expect(matches.last.entry.title, 'One Piece Film Red');
  });

  test('a source that throws is skipped, not fatal', () async {
    final matcher = SourceMatcher(sources: [
      _MockSource(id: 'dead', name: 'Dead', keyPrefix: 'd', throws: true),
      _MockSource(id: 'live', name: 'Live', keyPrefix: 'l', entries: const [_onePiece]),
    ]);

    final matches = await matcher.searchAll('One Piece');
    expect(matches, hasLength(1));
    expect(matches.single.sourceName, 'Live');
  });

  test('an unrelated result is not offered as a match', () async {
    final matcher = SourceMatcher(sources: [
      _MockSource(
        id: 's',
        name: 'S',
        keyPrefix: 's',
        entries: const [
          SourceEntry(
            sourceId: 's',
            key: '/y',
            title: 'Berserk',
            coverUrl: '',
          ),
        ],
      ),
    ]);
    expect(await matcher.searchAll('One Piece'), isEmpty);
    expect(await matcher.matchOnSources('One Piece'), isNull);
  });

  test('an empty query searches nothing', () async {
    final matcher = SourceMatcher(sources: [
      _MockSource(id: 's', name: 'S', keyPrefix: 's', entries: const [_onePiece]),
    ]);
    expect(await matcher.searchAll('   '), isEmpty);
  });

  test('migrateToSource re-points the title and keeps the position', () {
    final matcher = SourceMatcher(sources: [
      _MockSource(id: 'source_alpha', name: 'Alpha', keyPrefix: 'wc', entries: const [_onePiece]),
    ]);
    final match = SourceMatch(
      source: matcher.sources.first,
      entry: _onePiece,
    );
    final migrated = matcher.migrateToSource(_stub(), match);

    expect(migrated.key, Bookmark.keyFor(prefix: 'wc', key: '/manga/one-piece'));
    expect(migrated.sourceId, 'source_alpha');
    expect(migrated.sourceKey, '/manga/one-piece');
    expect(migrated.title, 'One Piece');
    expect(migrated.coverUrl, 'https://covers/op.jpg');

    // Chapter ids belong to the old source and must not follow.
    expect(migrated.completedChapterIds, isEmpty);
    expect(migrated.lastChapterId, isEmpty);
    // The position does, so the reader resumes near where it was.
    expect(migrated.lastChapterIndex, 3);
    expect(migrated.page, 7);
    expect(migrated.chapterCount, 1112);
    // Series-level metadata survives.
    expect(migrated.categories, ['Reading']);
    expect(migrated.status, 'reading');
  });

  test('migrateToSource merges instead of duplicating an existing row', () {
    final key = Bookmark.keyFor(prefix: 'wc', key: '/manga/one-piece');
    final existing = Bookmark(
      key: key,
      title: 'One Piece (Official)',
      sourceId: 'source_alpha',
      sourceKey: '/manga/one-piece',
      status: 'completed',
      categories: const ['Favorites'],
      updatedAt: DateTime.utc(2026, 11, 1),
    );
    final matcher = SourceMatcher(
      sources: [
        _MockSource(id: 'source_alpha', name: 'Alpha', keyPrefix: 'wc', entries: const [_onePiece]),
      ],
      existingBookmarks: {key: existing},
    );
    final migrated = matcher.migrateToSource(
      _stub(),
      SourceMatch(source: matcher.sources.first, entry: _onePiece),
    );

    expect(migrated.key, key);
    expect(migrated.title, 'One Piece (Official)', reason: 'existing title wins');
    expect(migrated.status, 'completed', reason: 'existing status wins');
    expect(migrated.categories, containsAll(['Reading', 'Favorites']));
  });
}
