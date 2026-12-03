import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/download_notification_manager.dart';

void main() {
  test('NoOpDownloadNotificationManager records calls without platform errors', () async {
    final manager = NoOpDownloadNotificationManager();
    await manager.init();
    final granted = await manager.requestNotificationPermission();
    expect(granted, isTrue);

    await manager.startOngoing(
      title: 'Downloading: Manga',
      text: 'Ch 1 • Page 1/10 (1/3 chapters)',
      progress: 1,
      maxProgress: 10,
      isPaused: false,
    );
    expect(manager.startOngoingCalls, 1);
    expect(manager.lastTitle, 'Downloading: Manga');
    expect(manager.lastText, 'Ch 1 • Page 1/10 (1/3 chapters)');
    expect(manager.lastProgress, 1);
    expect(manager.lastMaxProgress, 10);
    expect(manager.lastIsPaused, isFalse);

    await manager.updateProgress(
      title: 'Downloading: Manga',
      text: 'Ch 1 • Page 2/10 (1/3 chapters)',
      progress: 2,
      maxProgress: 10,
      isPaused: false,
    );
    expect(manager.updateProgressCalls, 1);
    expect(manager.lastProgress, 2);

    await manager.stopOngoing();
    expect(manager.stopOngoingCalls, 1);

    await manager.showComplete(completedCount: 3, failedCount: 0);
    expect(manager.showCompleteCalls, 1);
    expect(manager.lastCompletedCount, 3);
    expect(manager.lastFailedCount, 0);
  });
}
