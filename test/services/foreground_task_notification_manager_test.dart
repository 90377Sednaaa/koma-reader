import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/foreground_task_notification_manager.dart';

void main() {
  test('ForegroundTaskNotificationManager can be initialized and handles callbacks', () async {
    bool paused = false;
    bool resumed = false;
    bool cancelled = false;
    bool opened = false;

    final manager = ForegroundTaskNotificationManager(
      onPause: () => paused = true,
      onResume: () => resumed = true,
      onCancel: () => cancelled = true,
      onOpenQueue: () => opened = true,
    );

    await manager.init();
    final granted = await manager.requestNotificationPermission();
    expect(granted, isTrue);

    await manager.startOngoing(
      title: 'Downloading: Title',
      text: 'Ch 1 • Page 1/5',
      progress: 1,
      maxProgress: 5,
      isPaused: false,
    );

    await manager.updateProgress(
      title: 'Downloading: Title',
      text: 'Ch 1 • Page 2/5',
      progress: 2,
      maxProgress: 5,
      isPaused: false,
    );

    await manager.stopOngoing();
    await manager.showComplete(completedCount: 1, failedCount: 0);

    expect(paused, isFalse);
    expect(resumed, isFalse);
    expect(cancelled, isFalse);
    expect(opened, isFalse);
  });
}
