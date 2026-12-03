import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/app_bootstrap.dart';

void main() {
  group('AppBootstrap', () {
    test(
        'local primary source becomes ready without waiting on slow extension warmup',
        () async {
      final extCompleter = Completer<void>();
      final bgCompleter = Completer<void>();

      final bootstrap = AppBootstrap(
        loadTheme: () async {},
        loadMangaPrefs: () async {},
        loadPrimarySource: () async {},
        primarySourceId: () => 'local',
        warmExtensions: () => extCompleter.future,
        backgroundTasks: [
          () => bgCompleter.future,
        ],
      );

      await bootstrap.start();

      expect(bootstrap.isReady, isTrue);
      expect(bootstrap.extensionsReady, isFalse);

      extCompleter.complete();
      await Future<void>.delayed(Duration.zero);
      expect(bootstrap.extensionsReady, isTrue);

      bgCompleter.complete();
      bootstrap.dispose();
    });

    test('community extension primary source waits for extension warmup',
        () async {
      final extCompleter = Completer<void>();
      var readyNotified = false;

      final bootstrap = AppBootstrap(
        loadTheme: () async {},
        loadMangaPrefs: () async {},
        loadPrimarySource: () async {},
        primarySourceId: () => 'mihon_12345',
        warmExtensions: () => extCompleter.future,
      );
      bootstrap.addListener(() {
        if (bootstrap.isReady) readyNotified = true;
      });

      final startFuture = bootstrap.start();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(bootstrap.isReady, isFalse);
      expect(readyNotified, isFalse);

      extCompleter.complete();
      await startFuture;

      expect(bootstrap.extensionsReady, isTrue);
      expect(bootstrap.isReady, isTrue);
      expect(readyNotified, isTrue);

      bootstrap.dispose();
    });

    test('failing background tasks never stall boot readiness', () async {
      final bootstrap = AppBootstrap(
        loadTheme: () async {},
        loadMangaPrefs: () async {},
        loadPrimarySource: () async {},
        primarySourceId: () => 'local',
        warmExtensions: () async => throw StateError('ext boom'),
        backgroundTasks: [
          () async => throw StateError('crash log boom'),
          () async => throw StateError('download boom'),
        ],
      );

      await bootstrap.start();

      expect(bootstrap.isReady, isTrue);
      bootstrap.dispose();
    });
  });
}
