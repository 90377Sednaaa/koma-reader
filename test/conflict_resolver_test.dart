import 'package:koma/tracker/sync/conflict_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

TrackerFieldValues vals(int progress, {String status = 'CURRENT'}) =>
    TrackerFieldValues(progress: progress, progressVolumes: 0, statusRaw: status);

void main() {
  group('reconcileTrackerEntry', () {
    test('remote-only advance adopts remote position', () {
      final r = reconcileTrackerEntry(
        remote: vals(1155),
        cachedRemoteProgress: 1150,
        cachedRemoteStatusRaw: 'CURRENT',
        localProgress: 1150,
        lastPushedProgress: 1150,
        syncStatus: true,
      );
      expect(r.pushProgress, isNull); // never echoes a pulled change
      expect(r.applyRemote.progress, 1155);
      expect(r.localWon, isFalse);
    });

    test('local-only advance schedules a push and keeps local position', () {
      final r = reconcileTrackerEntry(
        remote: vals(20),
        cachedRemoteProgress: 18,
        cachedRemoteStatusRaw: 'CURRENT',
        localProgress: 25,
        lastPushedProgress: 18,
        syncStatus: true,
      );
      expect(r.pushProgress, 25);
      expect(r.applyRemote.progress, 25);
      expect(r.localWon, isTrue);
    });

    test('both advanced: higher wins, divergence flagged', () {
      final r = reconcileTrackerEntry(
        remote: vals(30),
        cachedRemoteProgress: 20,
        cachedRemoteStatusRaw: 'CURRENT',
        localProgress: 28,
        lastPushedProgress: 20,
        syncStatus: true,
      );
      expect(r.diverged, isTrue);
      expect(r.pushProgress, isNull); // remote 30 > local 28: nothing to push
      expect(r.applyRemote.progress, 30);
    });

    test('both advanced with local ahead: local wins', () {
      final r = reconcileTrackerEntry(
        remote: vals(22),
        cachedRemoteProgress: 20,
        cachedRemoteStatusRaw: 'CURRENT',
        localProgress: 31,
        lastPushedProgress: 20,
        syncStatus: true,
      );
      expect(r.diverged, isTrue);
      expect(r.pushProgress, 31);
      expect(r.applyRemote.progress, 31);
    });

    test('tie between independently advanced sides resolves quietly', () {
      final r = reconcileTrackerEntry(
        remote: vals(25),
        cachedRemoteProgress: 20,
        cachedRemoteStatusRaw: 'CURRENT',
        localProgress: 25,
        lastPushedProgress: 20,
        syncStatus: true,
      );
      expect(r.diverged, isTrue);
      expect(r.pushProgress, isNull);
      expect(r.applyRemote.progress, 25);
    });

    test('status adopts remote change only when sync enabled', () {
      final adopted = reconcileTrackerEntry(
        remote: vals(5, status: 'PAUSED'),
        cachedRemoteProgress: 5,
        cachedRemoteStatusRaw: 'CURRENT',
        localProgress: 5,
        lastPushedProgress: 5,
        syncStatus: true,
      );
      expect(adopted.applyRemote.statusRaw, 'PAUSED');

      final ignored = reconcileTrackerEntry(
        remote: vals(5, status: 'PAUSED'),
        cachedRemoteProgress: 5,
        cachedRemoteStatusRaw: 'CURRENT',
        localProgress: 5,
        lastPushedProgress: 5,
        syncStatus: false,
      );
      expect(ignored.applyRemote.statusRaw, 'CURRENT');
    });

    test('unchanged state produces a no-op reconciliation', () {
      final r = reconcileTrackerEntry(
        remote: vals(12),
        cachedRemoteProgress: 12,
        cachedRemoteStatusRaw: 'CURRENT',
        localProgress: 12,
        lastPushedProgress: 12,
        syncStatus: true,
      );
      expect(r.pushProgress, isNull);
      expect(r.diverged, isFalse);
      expect(r.applyRemote.progress, 12);
    });

    test('local regression below lastPush never schedules a push', () {
      final r = reconcileTrackerEntry(
        remote: vals(40),
        cachedRemoteProgress: 40,
        cachedRemoteStatusRaw: 'CURRENT',
        localProgress: 10, // reread attempt in-app
        lastPushedProgress: 40,
        syncStatus: true,
      );
      expect(r.pushProgress, isNull);
      expect(r.applyRemote.progress, 40);
    });
  });
}
