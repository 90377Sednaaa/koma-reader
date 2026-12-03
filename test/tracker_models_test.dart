import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:flutter_test/flutter_test.dart';

DateTime _utc(int y, [int m = 1, int d = 1]) => DateTime.utc(y, m, d);

void main() {
  group('TrackerMangaMapping serialization', () {
    final mapping = TrackerMangaMapping(
      tracker: 'anilist',
      trackerMangaId: 30013,
      bookmarkKey: 'mdabc-uuid',
      sourceId: 'source_beta',
      sourceKey: 'abc-uuid',
      titleSnapshot: 'One Piece',
      coverUrl: 'https://img/x.jpg',
      statusRaw: 'CURRENT',
      progress: 1150,
      progressVolumes: 98,
      score100: 95,
      mediaChapters: null,
      notes: '',
      startedAt: _utc(2023, 1, 15),
      remoteUpdatedAt: _utc(2026, 8, 23),
    );

    test('document id is deterministic', () {
      expect(mapping.documentId, 'anilist:30013');
    });

    test('map roundtrip preserves every field', () {
      final restored = TrackerMangaMapping.fromMap(mapping.toMap());
      expect(restored.trackerMangaId, 30013);
      expect(restored.bookmarkKey, 'mdabc-uuid');
      expect(restored.status, TrackerStatus.reading);
      expect(restored.progress, 1150);
      expect(restored.score100, 95);
      expect(restored.startedAt, _utc(2023, 1, 15));
      expect(restored.state, TrackerMappingState.ok);
    });

    test('decodes missing fields as defaults', () {
      final minimal = TrackerMangaMapping.fromMap({
        'tracker': 'anilist',
        'trackerMangaId': 42,
      });
      expect(minimal.progress, 0);
      expect(minimal.bookmarkKey, '');
      expect(minimal.statusRaw, 'PLANNING'); // safe default until first pull
      expect(minimal.state, TrackerMappingState.unmatched);
    });

    test('accepts epoch-millis timestamps (Firestore ints)', () {
      final restored = TrackerMangaMapping.fromMap({
        'tracker': 'anilist',
        'trackerMangaId': 1,
        'remoteUpdatedAt': _utc(2026).millisecondsSinceEpoch,
      });
      expect(restored.remoteUpdatedAt, _utc(2026));
    });
  });

  group('TrackerAccount serialization', () {
    test('map roundtrip preserves fields and summary', () {
      final account = TrackerAccount(
        trackerId: 'anilist',
        username: 'KomaReader',
        trackerUserId: 845211,
        avatarUrl: 'https://img/a.png',
        connectedAt: _utc(2026, 8, 24),
        connectionState: TrackerConnectionState.connected,
        lastSyncSummary:
            const SyncSummary(syncedCount: 48, updatedCount: 12, unmatchedCount: 2),
      );
      final restored = TrackerAccount.fromMap(account.toMap());
      expect(restored.username, 'KomaReader');
      expect(restored.trackerUserId, 845211);
      expect(restored.connectionState, TrackerConnectionState.connected);
      expect(restored.lastSyncSummary!.syncedCount, 48);
      expect(restored.lastSyncSummary!.unmatchedCount, 2);
    });
  });
}
