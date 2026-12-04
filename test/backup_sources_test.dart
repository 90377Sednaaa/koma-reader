import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/services/backup/backup_sources.dart';

void main() {
  test('local and dynamic extension sources resolve in both directions', () {
    expect(mihonIdForSource('local'), kLocalMihonSourceId);
    expect(sourceIdForMihonId(kLocalMihonSourceId), 'local');
    expect(sourceIdForMihonId(999), isNull);
    // Must equal `LocalSource.keyPrefix` verbatim: a different prefix here
    // means a restored local title never matches the row already on disk.
    expect(keyPrefixForSource('local'), 'local:');
    expect(keyPrefixForSource('nope'), '');
    expect(sourceDisplayName('local'), 'Local');
  });

  test('canonicalBookmarkKey agrees with what the app writes natively', () {
    // The exact expression detail_screen/reader_screen use to key a row.
    const prefix = 'local:';
    const sourceKey = 'My Manga';
    final native = Bookmark(
      key: Bookmark.keyFor(prefix: prefix, key: sourceKey),
      title: 'My Manga',
      sourceId: 'local',
      sourceKey: sourceKey,
    );
    expect(native.key, 'local:My Manga');
    expect(canonicalBookmarkKey(native), native.key);

    // A pre-fix row carries the raw form; canonicalizing must fold it back.
    final legacy = Bookmark(
      key: '$prefix$sourceKey',
      title: 'My Manga',
      sourceId: 'local',
      sourceKey: sourceKey,
    );
    expect(canonicalBookmarkKey(legacy), native.key);

    // Rows with no resolvable source keep their key untouched.
    final jikan = Bookmark(key: 'mal123', title: 'Legacy', malId: 123);
    expect(canonicalBookmarkKey(jikan), 'mal123');
  });

  test('rekeyedBookmark preserves every field and only swaps identity', () {
    final original = Bookmark(
      key: 'legacy',
      title: 'One Piece',
      coverUrl: 'c',
      sourceId: 'mihon_1',
      sourceKey: '/x',
      lastChapterId: '/c2',
      lastChapterLabel: 'Ch. 2',
      lastChapterIndex: 4,
      page: 7,
      totalPages: 19,
      chapterCount: 9,
      completedChapterIds: const ['/c1', '/c2'],
      pinnedChapterId: '/c1',
      pinnedChapterIndex: 3,
      status: 'reading',
      score100: 85,
      categories: const ['Reading'],
      updatedAt: DateTime.utc(2026, 10, 23, 12),
    );
    final moved = rekeyedBookmark(original, 'canonical');
    expect(moved.key, 'canonical');
    expect(moved.toMap(), original.toMap());
    expect(moved.updatedAt, original.updatedAt);
    // Same key is a no-op, not a rebuild.
    expect(identical(rekeyedBookmark(original, 'legacy'), original), isTrue);
  });

  test('series keys and urls round-trip for local and extension sources', () {
    const extId = 'mihon_123456789012345';
    expect(sourceKeyFromMihonUrl('local', 'berserk'), 'berserk');
    expect(sourceKeyFromMihonUrl('local', ''), isNull);
    expect(mihonUrlFor('local', 'berserk', 'Berserk'), 'berserk');

    expect(sourceKeyFromMihonUrl(extId, '/series/one-piece'), '/series/one-piece');
    expect(sourceKeyFromMihonUrl(extId, ''), isNull);
    expect(mihonUrlFor(extId, '/series/one-piece', 'One Piece'), '/series/one-piece');
  });

  test('chapter ids pass through unchanged between Mihon and Koma forms', () {
    const extId = 'mihon_123456789012345';
    expect(chapterIdFromMihon(extId, '/chapters/01JC1'), '/chapters/01JC1');
    expect(mihonChapterUrlFor(extId, '/chapters/01JC1'), '/chapters/01JC1');
    expect(chapterIdFromMihon('local', 'ch-01.cbz'), 'ch-01.cbz');
    expect(mihonChapterUrlFor('local', 'ch-01.cbz'), 'ch-01.cbz');
  });

  test('viewer maps onto ReaderMode names and back', () {
    expect(readerModeNameForViewer(1), 'ltr');
    expect(readerModeNameForViewer(2), 'rtl');
    expect(readerModeNameForViewer(3), 'vertical');
    expect(readerModeNameForViewer(4), 'vertical');
    expect(readerModeNameForViewer(5), 'vertical');
    expect(readerModeNameForViewer(0), isNull);
    expect(readerModeNameForViewer(6), isNull);
    expect(viewerForReaderModeName('ltr'), 1);
    expect(viewerForReaderModeName('rtl'), 2);
    expect(viewerForReaderModeName('vertical'), 4);
    expect(viewerForReaderModeName(''), 0);
    expect(viewerForReaderModeName('unknown'), 0);
    expect(readerModeNameForViewer(viewerForReaderModeName('')), isNull);
    expect(kAniListSyncId, 2);
  });

  test('mihon_* dynamic extension sources resolve in both directions', () {
    const extId = 'mihon_123456789012345';
    const numericId = 123456789012345;
    expect(mihonIdForSource(extId), numericId);
    // Uninstalled dynamic source returns null so unsupported resolver runs.
    expect(sourceIdForMihonId(numericId), isNull);
    expect(
      sourceIdForMihonId(numericId, installedSourceIds: const {'local'}),
      isNull,
    );
    // Installed dynamic source resolves directly.
    expect(
      sourceIdForMihonId(numericId, installedSourceIds: const {extId}),
      extId,
    );
    // Key prefix matches MihonSourceAdapter's deterministic prefix.
    expect(
      keyPrefixForSource(extId),
      mihonKeyPrefixForSourceId('123456789012345'),
    );
    expect(keyPrefixForSource(extId).startsWith('mhn'), isTrue);
    expect(sourceKeyFromMihonUrl(extId, '/manga/berserk'), '/manga/berserk');
    expect(mihonUrlFor(extId, '/manga/berserk', 'Berserk'), '/manga/berserk');
    expect(chapterIdFromMihon(extId, '/chapter/1'), '/chapter/1');
    expect(mihonChapterUrlFor(extId, '/chapter/1'), '/chapter/1');
  });

  // Legacy identities are recognised by bookmark-key prefix alone. Nothing
  // here names, contacts or scrapes a site: the table is only the id mapping a
  // restore needs so an archived row lands on the extension that opens it.
  LegacySourceIdentity identityFor(String prefix) =>
      kLegacySourceIdentities.firstWhere((i) => i.keyPrefix == prefix);

  test('every legacy prefix maps to the extension id its export recorded', () {
    expect(
      kLegacySourceIdentities.map((i) => i.keyPrefix).toList(),
      // Longest prefix first, so `mkak` is never mistaken for `mk`.
      ['mkak', 'wc', 'md', 'mk'],
    );
    for (final identity in kLegacySourceIdentities) {
      expect(identity.sourceId, 'mihon_${identity.mihonId}');
      expect(legacyIdentityForMihonId(identity.mihonId), same(identity));
      expect(keyPrefixForSource(identity.sourceId), isNotEmpty);
    }
    expect(legacyIdentityForMihonId(0), isNull);
    expect(legacyIdentityForMihonId(999), isNull);
  });

  test('legacy series urls round-trip to their pre-extension keys', () {
    // A slug-bearing series url: the export keeps the id AND appends a slug
    // derived from the title.
    final slugged = identityFor('wc');
    expect(slugged.urlFor('01JABC', 'One Piece'), '/series/01JABC/one-piece');
    expect(slugged.seriesKeyFromUrl('/series/01JABC/one-piece'), '01JABC');
    expect(slugged.legacyKeyFor('01JABC'), 'wc01JABC');
    expect(
      legacyKeyFromMihonUrl(slugged.mihonId, '/series/01JABC/one-piece'),
      'wc01JABC',
    );

    // The slug-less shapes keep the bare series key.
    for (final prefix in const ['md', 'mk', 'mkak']) {
      final identity = identityFor(prefix);
      expect(identity.urlFor('9b0c1f', 'X'), '/manga/9b0c1f');
      expect(identity.seriesKeyFromUrl('/manga/9b0c1f'), '9b0c1f');
      expect(identity.legacyKeyFor('9b0c1f'), '${prefix}9b0c1f');
      expect(
        legacyKeyFromMihonUrl(identity.mihonId, '/manga/9b0c1f'),
        '${prefix}9b0c1f',
      );
    }

    expect(legacyKeyFromMihonUrl(slugged.mihonId, ''), isNull);
    expect(legacyKeyFromMihonUrl(999, '/manga/9b0c1f'), isNull);
  });

  test('legacy chapter ids move to the form the extension reports', () {
    // Ids the extension already reports pass through untouched.
    for (final prefix in const ['wc', 'md']) {
      final identity = identityFor(prefix);
      expect(identity.chapterIdFor('/chapters/01JC1'), '/chapters/01JC1');
      expect(identity.chapterIdFor('chapter-uuid'), 'chapter-uuid');
      expect(identity.chapterIdFor(''), '');
    }

    // Stored as an absolute url, reported as a path.
    final stripped = identityFor('mk');
    expect(
      stripped.chapterIdFor('https://legacy.example/manga/berserk/c1/1'),
      '/manga/berserk/c1/1',
    );
    expect(
      stripped.chapterIdFor('/manga/berserk/c1/1'),
      '/manga/berserk/c1/1',
    );

    // Stored as `<series>/<chapter>`, reported as `/manga/<series>/<chapter>`.
    final prefixed = identityFor('mkak');
    expect(prefixed.chapterIdFor('berserk/c1'), '/manga/berserk/c1');
    // Idempotent: an id already in extension form passes through.
    expect(prefixed.chapterIdFor('/manga/berserk/c1'), '/manga/berserk/c1');
    expect(
      prefixed.chapterIdFor('https://legacy.example/manga/berserk/c1'),
      'https://legacy.example/manga/berserk/c1',
    );
  });

  test('a legacy row is recognised by key prefix, not by source id', () {
    final identity = identityFor('wc');
    // The stored source id of an archived row is whatever the old build wrote;
    // only the key prefix decides, so any id resolves the same way.
    expect(
      legacyIdentityForBookmark(Bookmark(
        key: 'wc01JABC',
        title: 'One Piece',
        sourceId: 'archived',
        sourceKey: '01JABC',
      )),
      same(identity),
    );
    expect(
      legacyIdentityForBookmark(
        Bookmark(key: 'local:a', title: 'A', sourceId: 'local'),
      ),
      isNull,
    );
    expect(
      legacyIdentityForBookmark(
        Bookmark(key: 'mhnabc', title: 'A', sourceId: 'mihon_1'),
      ),
      isNull,
    );
    expect(
      legacyIdentityForBookmark(
        Bookmark(key: 'zz1', title: 'A', sourceId: 'archived'),
      ),
      isNull,
    );
  });

  test('rehomeLegacyBookmark moves read state, not just identity', () {
    final identity = identityFor('mk');
    final legacy = Bookmark(
      key: 'mkberserk',
      title: 'Berserk',
      sourceId: 'archived',
      sourceKey: 'berserk',
      lastChapterId: 'https://legacy.example/manga/berserk/c3/1',
      pinnedChapterId: 'https://legacy.example/manga/berserk/c2/1',
      completedChapterIds: const [
        'https://legacy.example/manga/berserk/c1/1',
        'https://legacy.example/manga/berserk/c2/1',
      ],
      updatedAt: DateTime.utc(2026, 11, 1),
    );
    final rehomed = rehomeLegacyBookmark(legacy)!;
    expect(rehomed.sourceId, identity.sourceId);
    expect(rehomed.sourceKey, '/manga/berserk');
    expect(rehomed.lastChapterId, '/manga/berserk/c3/1');
    expect(rehomed.pinnedChapterId, '/manga/berserk/c2/1');
    expect(rehomed.completedChapterIds, [
      '/manga/berserk/c1/1',
      '/manga/berserk/c2/1',
    ]);

    // No read state -> identity-only move, same row otherwise.
    final fresh = Bookmark(
      key: 'wc01JABC',
      title: 'One Piece',
      sourceId: 'archived',
      sourceKey: '01JABC',
    );
    final moved = rehomeLegacyBookmark(fresh)!;
    expect(moved.lastChapterId, isEmpty);
    expect(moved.completedChapterIds, isEmpty);
    expect(legacyReadStateForExtension(identity, fresh), same(fresh));
  });

  test('rehomeLegacyBookmark lands on the extension identity', () {
    final identity = identityFor('wc');
    final legacy = Bookmark(
      key: 'wc01JABC',
      title: 'One Piece',
      coverUrl: 'https://covers.example/op',
      sourceId: 'archived',
      sourceKey: '01JABC',
      lastChapterId: '/chapters/01JC2',
      completedChapterIds: const ['/chapters/01JC1', '/chapters/01JC2'],
      status: 'reading',
      updatedAt: DateTime.utc(2026, 10, 23, 12),
    );
    final rehomed = rehomeLegacyBookmark(legacy)!;
    // Same identity the Mihon half of the same backup derives, so a merge
    // cannot produce a duplicate.
    expect(rehomed.sourceId, identity.sourceId);
    expect(rehomed.sourceKey, '/series/01JABC/one-piece');
    expect(
      rehomed.key,
      Bookmark.keyFor(
        prefix: keyPrefixForSource(identity.sourceId),
        key: '/series/01JABC/one-piece',
      ),
    );
    // Only identity moves - progress and metadata are preserved verbatim.
    expect(rehomed.title, legacy.title);
    expect(rehomed.coverUrl, legacy.coverUrl);
    expect(rehomed.completedChapterIds, legacy.completedChapterIds);
    expect(rehomed.lastChapterId, legacy.lastChapterId);
    expect(rehomed.status, legacy.status);
    expect(rehomed.updatedAt, legacy.updatedAt);

    // Rows outside the legacy family are left for the caller to handle.
    expect(
      rehomeLegacyBookmark(
        Bookmark(key: 'local:a', title: 'A', sourceId: 'local'),
      ),
      isNull,
    );
    // A legacy key with no series key cannot be re-homed.
    expect(
      rehomeLegacyBookmark(
        Bookmark(key: 'wc', title: 'A', sourceId: 'archived'),
      ),
      isNull,
    );
  });
}
