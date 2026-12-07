import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'download_notification_manager.dart';

@pragma('vm:entry-point')
void komaDownloadTaskCallback() {
  FlutterForegroundTask.setTaskHandler(KomaDownloadTaskHandler());
}

class KomaDownloadTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}

  @override
  void onNotificationButtonPressed(String id) {
    FlutterForegroundTask.sendDataToMain(id);
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.sendDataToMain('open_queue');
  }
}

class ForegroundTaskNotificationManager implements DownloadNotificationManager {
  ForegroundTaskNotificationManager({
    this.onPause,
    this.onResume,
    this.onCancel,
    this.onOpenQueue,
  });

  VoidCallback? onPause;
  VoidCallback? onResume;
  VoidCallback? onCancel;
  VoidCallback? onOpenQueue;

  bool _initialized = false;

  static const String notificationIconMetaDataName =
      'app.koma.reader.NOTIFICATION_ICON';

  static const NotificationIcon _notificationIcon = NotificationIcon(
    metaDataName: notificationIconMetaDataName,
  );

  static const _activeButtons = [
    NotificationButton(id: 'btn_pause', text: 'Pause'),
    NotificationButton(id: 'btn_cancel', text: 'Cancel'),
  ];

  static const _pausedButtons = [
    NotificationButton(id: 'btn_resume', text: 'Resume'),
    NotificationButton(id: 'btn_cancel', text: 'Cancel'),
  ];

  @override
  Future<void> init() async {
    if (_initialized) return;
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) {
      _initialized = true;
      return;
    }

    try {
      FlutterForegroundTask.initCommunicationPort();
      FlutterForegroundTask.addTaskDataCallback(_handleTaskData);

      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'koma_downloads',
          channelName: 'Chapter Downloads',
          channelDescription:
              'Notifications for active and queued manga chapter downloads',
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
          onlyAlertOnce: true,
        ),
        iosNotificationOptions: const IOSNotificationOptions(
          showNotification: true,
          playSound: false,
        ),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          autoRunOnBoot: false,
          allowWakeLock: true,
          allowWifiLock: true,
          stopWithTask: false,
        ),
      );
      _initialized = true;
    } catch (e) {
      debugPrint('ForegroundTaskNotificationManager init error: $e');
    }
  }

  void _handleTaskData(Object data) {
    if (data == 'btn_pause') {
      onPause?.call();
    } else if (data == 'btn_resume') {
      onResume?.call();
    } else if (data == 'btn_cancel') {
      onCancel?.call();
    } else if (data == 'open_queue') {
      onOpenQueue?.call();
    }
  }

  @override
  Future<bool> requestNotificationPermission() async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return true;
    try {
      final status = await FlutterForegroundTask.checkNotificationPermission();
      if (status == NotificationPermission.granted) return true;
      final requested =
          await FlutterForegroundTask.requestNotificationPermission();
      return requested == NotificationPermission.granted;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> startOngoing({
    required String title,
    required String text,
    required int progress,
    required int maxProgress,
    required bool isPaused,
  }) async {
    await init();
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;

    try {
      final isRunning = await FlutterForegroundTask.isRunningService;
      if (isRunning) {
        await updateProgress(
          title: title,
          text: text,
          progress: progress,
          maxProgress: maxProgress,
          isPaused: isPaused,
        );
        return;
      }

      await FlutterForegroundTask.startService(
        serviceId: 1001,
        serviceTypes: [ForegroundServiceTypes.dataSync],
        notificationTitle: title,
        notificationText: text,
        notificationIcon: _notificationIcon,
        notificationButtons: isPaused ? _pausedButtons : _activeButtons,
        callback: komaDownloadTaskCallback,
      );
    } catch (e) {
      debugPrint('startService error: $e');
    }
  }

  @override
  Future<void> updateProgress({
    required String title,
    required String text,
    required int progress,
    required int maxProgress,
    required bool isPaused,
  }) async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    try {
      final isRunning = await FlutterForegroundTask.isRunningService;
      if (!isRunning) {
        await startOngoing(
          title: title,
          text: text,
          progress: progress,
          maxProgress: maxProgress,
          isPaused: isPaused,
        );
        return;
      }

      await FlutterForegroundTask.updateService(
        notificationTitle: title,
        notificationText: text,
        notificationIcon: _notificationIcon,
        notificationButtons: isPaused ? _pausedButtons : _activeButtons,
      );
    } catch (e) {
      debugPrint('updateService error: $e');
    }
  }

  @override
  Future<void> stopOngoing() async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    try {
      final isRunning = await FlutterForegroundTask.isRunningService;
      if (isRunning) {
        await FlutterForegroundTask.stopService();
      }
    } catch (e) {
      debugPrint('stopService error: $e');
    }
  }

  @override
  Future<void> showComplete({
    required int completedCount,
    required int failedCount,
  }) async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    try {
      final title =
          failedCount == 0 ? 'Downloads Complete' : 'Downloads Finished';
      final text = failedCount == 0
          ? '$completedCount ${completedCount == 1 ? "chapter" : "chapters"} downloaded successfully'
          : '$completedCount downloaded, $failedCount failed';

      await FlutterForegroundTask.startService(
        serviceId: 1002,
        serviceTypes: [ForegroundServiceTypes.shortService],
        notificationTitle: title,
        notificationText: text,
        notificationIcon: _notificationIcon,
        notificationButtons: const [],
        callback: komaDownloadTaskCallback,
      );

      // Dismiss completion notice after 8 seconds
      unawaited(Future<void>.delayed(const Duration(seconds: 8), () async {
        try {
          if (await FlutterForegroundTask.isRunningService) {
            await FlutterForegroundTask.stopService();
          }
        } catch (_) {}
      }));
    } catch (e) {
      debugPrint('showComplete error: $e');
    }
  }
}
