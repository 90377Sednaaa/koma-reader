import 'package:flutter/services.dart';

/// Thin Dart bridge pushing Continue Reading and Unread Updates snapshots to
/// Android's `ContinueReadingWidgetProvider` & `UpdatesWidgetProvider`.
class HomeWidgetSyncService {
  HomeWidgetSyncService({MethodChannel? channel})
      : _channel = channel ?? _defaultChannel;

  static const MethodChannel _defaultChannel = MethodChannel('koma/widgets');
  static final HomeWidgetSyncService instance = HomeWidgetSyncService();

  final MethodChannel _channel;

  Future<bool> updateWidgets({
    required List<({String key, String title, String subtitle})> continueItems,
    required List<({String key, String title, String subtitle})> updateItems,
    bool? appLocked,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'updateWidgets',
        <String, Object?>{
          'continueItems': [
            for (final item in continueItems.take(5))
              <String, String>{
                'key': item.key,
                'title': item.title,
                'subtitle': item.subtitle,
              },
          ],
          'updateItems': [
            for (final item in updateItems.take(5))
              <String, String>{
                'key': item.key,
                'title': item.title,
                'subtitle': item.subtitle,
              },
          ],
          'appLocked': ?appLocked,
        },
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }
}
