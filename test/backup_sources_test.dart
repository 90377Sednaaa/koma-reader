import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/backup/backup_sources.dart';

void main() {
  test('local and dynamic extension sources resolve in both directions', () {
    expect(mihonIdForSource('local'), kLocalMihonSourceId);
    expect(sourceIdForMihonId(kLocalMihonSourceId), 'local');
    expect(sourceIdForMihonId(999), isNull);
    expect(keyPrefixForSource('local'), 'loc');
    expect(keyPrefixForSource('nope'), '');
    expect(sourceDisplayName('local'), 'Local');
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
}
