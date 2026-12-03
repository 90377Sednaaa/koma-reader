import 'dart:async';

import 'package:flutter/services.dart';

/// Physical hardware volume button pressed while reader interception is active.
enum VolumeKeyDirection { up, down }

/// Bridge to Android's `koma/volume_keys` channel in `MainActivity.kt`.
///
/// When enabled while `ReaderScreen` is foregrounded and the user opted into
/// volume-key paging, native Android consumes `KEYCODE_VOLUME_UP` and
/// `KEYCODE_VOLUME_DOWN` in `dispatchKeyEvent` so media volume never changes
/// and the OS volume HUD stays hidden.
class VolumeKeyChannel {
  VolumeKeyChannel({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static const String channelName = 'koma/volume_keys';

  static final VolumeKeyChannel instance = VolumeKeyChannel();

  final MethodChannel _channel;
  final StreamController<VolumeKeyDirection> _controller =
      StreamController<VolumeKeyDirection>.broadcast();

  Stream<VolumeKeyDirection> get events => _controller.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onVolumeKey') {
      final raw = call.arguments?.toString();
      if (raw == 'up') {
        _controller.add(VolumeKeyDirection.up);
      } else if (raw == 'down') {
        _controller.add(VolumeKeyDirection.down);
      }
    }
    return null;
  }

  /// Tells Android whether to intercept hardware volume keys.
  ///
  /// Swallows [MissingPluginException] / [PlatformException] so desktop,
  /// web, and widget tests without a native binding never fail.
  Future<void> setInterceptEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<bool>(
        'setInterceptEnabled',
        {'enabled': enabled},
      );
    } on MissingPluginException {
      // Non-Android or widget test environment.
    } on PlatformException {
      // Best-effort native toggle.
    }
  }
}
