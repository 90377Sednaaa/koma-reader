import 'dart:async';

import 'package:flutter/foundation.dart';

/// Coordinates Koma's cold-start phases without blocking [runApp].
///
/// Frame 0 paints [SplashScreen] immediately while [start] runs two lanes in
/// parallel:
///   1. Critical gate: persisted theme/prefs/primary-source restore. If the
///      user's primary source is a community extension (`mihon_*`), [isReady]
///      also waits for the fast icon-less extension warmup; otherwise [isReady]
///      flips true immediately while extensions finish warming in the background.
///   2. Background lane: CrashLog, ReadEventStore, DownloadStack, connectivity,
///      and package info — started in parallel, never gating [isReady].
class AppBootstrap extends ChangeNotifier {
  AppBootstrap({
    required this.loadTheme,
    required this.loadMangaPrefs,
    required this.loadPrimarySource,
    required this.primarySourceId,
    required this.warmExtensions,
    this.loadOnboarding,
    this.backgroundTasks = const [],
    this.prefsTimeout = const Duration(milliseconds: 150),
  });

  final Future<void> Function() loadTheme;
  final Future<void> Function() loadMangaPrefs;
  final Future<void> Function() loadPrimarySource;
  final String Function() primarySourceId;
  final Future<void> Function() warmExtensions;
  final Future<void> Function()? loadOnboarding;
  final List<Future<void> Function()> backgroundTasks;

  /// Upper bound on persisted appearance/filter prefs before painting anyway.
  final Duration prefsTimeout;

  bool _isReady = false;
  bool _extensionsReady = false;
  bool _disposed = false;
  Future<void>? _startFuture;

  /// Elapsed milliseconds from [start] for each startup milestone.
  final Map<String, int> timingsMs = <String, int>{};

  bool get isReady => _isReady;
  bool get extensionsReady => _extensionsReady;

  Future<void> start() => _startFuture ??= _run();

  Future<void> _run() async {
    final sw = Stopwatch()..start();

    // Start extension warmup concurrently so it overlaps prefs I/O.
    final extFuture = warmExtensions().catchError((Object e) {
      debugPrint('AppBootstrap extension warmup error: $e');
    }).whenComplete(() {
      _extensionsReady = true;
      timingsMs['extensions'] = sw.elapsedMilliseconds;
      _notify();
    });

    await Future.wait<void>([
      loadTheme().timeout(prefsTimeout).catchError((Object _) {}),
      loadMangaPrefs().timeout(prefsTimeout).catchError((Object _) {}),
      loadPrimarySource().timeout(const Duration(seconds: 2)).catchError((Object _) {}),
      if (loadOnboarding != null)
        loadOnboarding!().timeout(const Duration(milliseconds: 600)).catchError((Object _) {}),
    ]);
    timingsMs['prefs'] = sw.elapsedMilliseconds;

    // Only block Home on community extensions when the user's selected primary
    // source is itself a community extension (`mihon_*`).
    if (primarySourceId().startsWith('mihon_')) {
      await extFuture;
    }

    _isReady = true;
    timingsMs['ready'] = sw.elapsedMilliseconds;
    if (kDebugMode) {
      debugPrint(
        'Koma boot ready in ${timingsMs['ready']}ms '
        '(prefs=${timingsMs['prefs']}ms, '
        'primary=${primarySourceId()}, '
        'extReady=$_extensionsReady)',
      );
    }
    _notify();

    // Launch non-blocking background tasks AFTER boot readiness so Frame 0 and
    // the Splash -> Home transition never compete with SQLite/migration I/O.
    for (final task in backgroundTasks) {
      unawaited(task().catchError((Object e) {
        debugPrint('AppBootstrap background task error: $e');
      }));
    }
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
