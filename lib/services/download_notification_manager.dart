import 'dart:async';

/// Abstract contract for managing foreground service notifications and action
/// buttons for chapter downloads. Allows decoupling [DownloadService] from
/// platform-specific notification plugins and enables platform-free testing.
abstract class DownloadNotificationManager {
  /// Initializes notification channels and listeners.
  Future<void> init();

  /// Requests notification permission (e.g. POST_NOTIFICATIONS on Android 13+).
  /// Returns `true` if permission is granted or not needed on the current platform.
  Future<bool> requestNotificationPermission();

  /// Starts the ongoing foreground service notification when a batch starts.
  Future<void> startOngoing({
    required String title,
    required String text,
    required int progress,
    required int maxProgress,
    required bool isPaused,
  });

  /// Updates progress or state of the ongoing notification.
  Future<void> updateProgress({
    required String title,
    required String text,
    required int progress,
    required int maxProgress,
    required bool isPaused,
  });

  /// Stops the ongoing foreground service notification when downloads finish or cancel.
  Future<void> stopOngoing();

  /// Displays a dismissible completion notification when all downloads finish.
  Future<void> showComplete({
    required int completedCount,
    required int failedCount,
  });
}

/// No-op implementation of [DownloadNotificationManager] used for tests and unsupported platforms.
class NoOpDownloadNotificationManager implements DownloadNotificationManager {
  int initCalls = 0;
  int startOngoingCalls = 0;
  int updateProgressCalls = 0;
  int stopOngoingCalls = 0;
  int showCompleteCalls = 0;
  String? lastTitle;
  String? lastText;
  int? lastProgress;
  int? lastMaxProgress;
  bool? lastIsPaused;
  int? lastCompletedCount;
  int? lastFailedCount;

  @override
  Future<void> init() async {
    initCalls++;
  }

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<void> startOngoing({
    required String title,
    required String text,
    required int progress,
    required int maxProgress,
    required bool isPaused,
  }) async {
    startOngoingCalls++;
    lastTitle = title;
    lastText = text;
    lastProgress = progress;
    lastMaxProgress = maxProgress;
    lastIsPaused = isPaused;
  }

  @override
  Future<void> updateProgress({
    required String title,
    required String text,
    required int progress,
    required int maxProgress,
    required bool isPaused,
  }) async {
    updateProgressCalls++;
    lastTitle = title;
    lastText = text;
    lastProgress = progress;
    lastMaxProgress = maxProgress;
    lastIsPaused = isPaused;
  }

  @override
  Future<void> stopOngoing() async {
    stopOngoingCalls++;
  }

  @override
  Future<void> showComplete({
    required int completedCount,
    required int failedCount,
  }) async {
    showCompleteCalls++;
    lastCompletedCount = completedCount;
    lastFailedCount = failedCount;
  }
}
