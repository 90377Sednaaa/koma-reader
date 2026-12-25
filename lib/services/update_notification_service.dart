import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../providers/updates_provider.dart';

/// Dart bridge to Android's [LibraryUpdateNotifier] (`koma/update_notifications`).
///
/// Posts a single grouped OS notification when a library update sweep finds new
/// chapters (respecting per-title mutes and lock-screen privacy), and handles
/// notification taps to open `UpdatesScreen` directly.
class UpdateNotificationService {
  UpdateNotificationService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'koma/update_notifications';

  static final UpdateNotificationService instance = UpdateNotificationService();

  final MethodChannel _channel;

  /// Test seam: enables channel invocation on non-Android host platforms.
  @visibleForTesting
  bool debugForceAndroid = false;

  VoidCallback? _onOpenUpdates;
  VoidCallback? _onOpenExtensions;
  bool _handlerInstalled = false;

  bool get _isSupported =>
      debugForceAndroid || (!kIsWeb && Platform.isAndroid);

  /// Posts a grouped new-chapters notification for [updates].
  ///
  /// Expects callers to have already filtered out muted/read titles and
  /// zero-delta baselines. Returns `true` when Android posted the alert.
  Future<bool> showNewChapters(
    List<TitleUpdate> updates, {
    bool hideContent = false,
  }) async {
    final valid = updates.where((u) => u.newCount > 0).toList(growable: false);
    if (valid.isEmpty || !_isSupported) return false;

    final totalNew = valid.fold<int>(0, (sum, u) => sum + u.newCount);
    final titles = [for (final u in valid) u.title];
    final items = [
      for (final u in valid)
        <String, Object>{
          'bookmarkKey': u.key,
          'title': u.title,
          'latestLabel': u.latestLabel,
          'newCount': u.newCount,
        },
    ];
    try {
      final shown = await _channel.invokeMethod<bool>(
        'showNewChapters',
        <String, Object>{
          'titles': titles,
          'totalNewChapters': totalNew,
          'hideContent': hideContent,
          'items': items,
        },
      );
      return shown ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Dismisses any active new-chapters OS notification (e.g. when the user
  /// opens the Updates screen or marks all updates read).
  Future<void> cancel() async {
    if (!_isSupported) return;
    try {
      await _channel.invokeMethod<bool>('cancel');
    } on MissingPluginException {
      // No-op on unsupported hosts.
    } on PlatformException {
      // Non-fatal.
    }
  }

  /// Drains any cold-start tap on the new-chapters notification so Koma
  /// navigates straight into `UpdatesScreen`.
  Future<bool> consumePendingOpenUpdates() async {
    if (!_isSupported) return false;
    try {
      final open =
          await _channel.invokeMethod<bool>('consumePendingOpenUpdates');
      return open ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Drains queued "Mark read" and "Download" quick actions tapped on grouped
  /// Android update notifications while Flutter was paused or terminated.
  Future<({List<String> markRead, List<String> download})>
      consumePendingNotificationActions() async {
    if (!_isSupported) return (markRead: const <String>[], download: const <String>[]);
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'consumePendingNotificationActions',
      );
      if (raw == null) {
        return (markRead: const <String>[], download: const <String>[]);
      }
      final markRead = (raw['markRead'] as List?)
              ?.whereType<String>()
              .where((s) => s.isNotEmpty)
              .toList(growable: false) ??
          const <String>[];
      final download = (raw['download'] as List?)
              ?.whereType<String>()
              .where((s) => s.isNotEmpty)
              .toList(growable: false) ??
          const <String>[];
      return (markRead: markRead, download: download);
    } on MissingPluginException {
      return (markRead: const <String>[], download: const <String>[]);
    } on PlatformException {
      return (markRead: const <String>[], download: const <String>[]);
    }
  }

  /// Posts a grouped OS notification when installed extensions have updates ready.
  Future<bool> showExtensionUpdates(List<String> extensionNames) async {
    final valid = extensionNames
        .map((n) => n.trim())
        .where((n) => n.isNotEmpty)
        .toList(growable: false);
    if (valid.isEmpty || !_isSupported) return false;
    try {
      final shown = await _channel.invokeMethod<bool>(
        'showExtensionUpdates',
        <String, Object>{'names': valid},
      );
      return shown ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Dismisses any active extension-updates OS notification.
  Future<void> cancelExtensionUpdates() async {
    if (!_isSupported) return;
    try {
      await _channel.invokeMethod<bool>('cancelExtensionUpdates');
    } on MissingPluginException {
      // No-op on unsupported hosts.
    } on PlatformException {
      // Non-fatal.
    }
  }

  /// Drains any cold-start tap on the extension-updates notification.
  Future<bool> consumePendingOpenExtensions() async {
    if (!_isSupported) return false;
    try {
      final open =
          await _channel.invokeMethod<bool>('consumePendingOpenExtensions');
      return open ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Subscribes to warm-start taps on the new-chapters OS notification.
  void setOnOpenUpdates(VoidCallback? callback) {
    _onOpenUpdates = callback;
    _syncMethodCallHandler();
  }

  /// Subscribes to warm-start taps on the extension-updates OS notification.
  void setOnOpenExtensions(VoidCallback? callback) {
    _onOpenExtensions = callback;
    _syncMethodCallHandler();
  }

  void _syncMethodCallHandler() {
    final needsHandler = _onOpenUpdates != null || _onOpenExtensions != null;
    if (needsHandler && !_handlerInstalled) {
      _handlerInstalled = true;
      _channel.setMethodCallHandler(_handleNativeCall);
    } else if (!needsHandler && _handlerInstalled) {
      _handlerInstalled = false;
      _channel.setMethodCallHandler(null);
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onOpenUpdates') {
      _onOpenUpdates?.call();
    } else if (call.method == 'onOpenExtensions') {
      _onOpenExtensions?.call();
    }
    return null;
  }
}
