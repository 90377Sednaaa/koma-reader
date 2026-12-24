import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/services/crash_log_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late CrashLogService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    service = CrashLogService();
    await service.init();
  });

  group('CrashLogService', () {
    test('initial state has empty logs', () {
      expect(service.logs, isEmpty);
      expect(service.summaryText, 'No errors logged');
    });

    test('recordError adds entry and notifies listeners', () async {
      var notified = false;
      service.addListener(() => notified = true);

      service.recordError(
        Exception('Test platform failure'),
        StackTrace.current,
        tag: 'MihonExtension',
        context: 'Source 12345 searchPage',
      );

      expect(notified, isTrue);
      expect(service.logs.length, 1);
      final log = service.logs.first;
      expect(log.tag, 'MihonExtension');
      expect(log.message, contains('Test platform failure'));
      expect(log.context, 'Source 12345 searchPage');
      expect(log.stackTrace, isNotNull);
      expect(service.summaryText, '1 error logged');
    });

    test('recordFlutterError formats details accurately', () async {
      final details = FlutterErrorDetails(
        exception: Exception('Widget build failed'),
        stack: StackTrace.current,
        library: 'widgets library',
        context: ErrorDescription('during layout pass'),
      );

      service.recordFlutterError(details);

      expect(service.logs.length, 1);
      final log = service.logs.first;
      expect(log.tag, 'FlutterError');
      expect(log.message, contains('Widget build failed'));
      expect(log.context, contains('during layout pass'));
    });

    test('persists logs to disk and reloads on init', () async {
      service.recordError('Fatal error message', null, tag: 'NativeHost');
      await service.flush();

      // Create a fresh service instance with the same mock storage
      final newService = CrashLogService();
      await newService.init();

      expect(newService.logs.length, 1);
      expect(newService.logs.first.message, 'Fatal error message');
      expect(newService.logs.first.tag, 'NativeHost');
    });

    test('caps at 100 entries and drops oldest', () async {
      for (var i = 0; i < 110; i++) {
        service.recordError('Error $i', null, tag: 'Bulk');
      }

      expect(service.logs.length, 100);
      expect(service.logs.first.message, 'Error 109'); // Newest first
      expect(service.logs.last.message, 'Error 10');
    });

    test('clear removes all entries from memory and storage', () async {
      service.recordError('Error 1', null);
      expect(service.logs.length, 1);

      await service.clear();
      expect(service.logs, isEmpty);
      expect(service.summaryText, 'No errors logged');

      final reloaded = CrashLogService();
      await reloaded.init();
      expect(reloaded.logs, isEmpty);
    });

    test('exportFormatted returns readable diagnostics block', () {
      service.recordError(
        'Null check operator used on null value',
        null,
        tag: 'Search',
      );

      final exported = service.exportFormatted();
      expect(exported, contains('=== KOMA CRASH & ERROR LOGS ==='));
      expect(exported, contains('[Search]'));
      expect(exported, contains('Null check operator used on null value'));
    });

    test('a burst of identical errors collapses into one counted entry', () {
      for (var i = 0; i < 8; i++) {
        service.recordError(
          'Null check operator used on a null value',
          StackTrace.current,
          tag: 'FlutterError',
        );
      }

      expect(service.logs, hasLength(1));
      expect(service.logs.first.count, 8);
      expect(service.logs.first.lastSeen, isNotNull);
      final exported = service.exportFormatted();
      expect(exported, contains('Occurrences: 8'));
      expect(exported, contains('Distinct errors: 1'));
    });

    test('different errors stay separate', () {
      service.recordError('Error A', null, tag: 'Search');
      service.recordError('Error B', null, tag: 'Search');
      expect(service.logs, hasLength(2));
    });

    test('known framework teardown noise is not logged', () {
      service.recordError(
        'MissingPluginException(No implementation found for method cancel '
        'on channel plugins.flutter.io/sample_stream/abc)',
        null,
        tag: 'FlutterError',
        context: 'while de-activating platform stream',
      );
      expect(service.logs, isEmpty);
    });

    test('exportFileName is a unique-looking .txt name', () {
      final name = service.exportFileName(DateTime(2026, 11, 7, 9, 14, 13));
      expect(name, 'koma-errors-20261107-091413.txt');
    });

    test('counted entries survive a persist/reload round trip', () async {
      service.recordError('Repeated', null, tag: 'Native');
      service.recordError('Repeated', null, tag: 'Native');
      await service.flush();

      final reloaded = CrashLogService();
      await reloaded.init();
      expect(reloaded.logs, hasLength(1));
      expect(reloaded.logs.first.count, 2);
    });

    test('exportFormatted redacts secrets, URLs, and device paths by default', () {
      service.recordError(
        'HTTP failed\n'
        'Authorization: Bearer supersecret123\n'
        'Cookie: session=abc123; cf_clearance=xyz\n'
        'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.c2lnbmF0dXJl\n'
        'https://api.example.com/private/path?token=leaked\n'
        '/data/user/0/app.koma.reader/files/secret.db\n'
        'at package:koma/services/api.dart:42',
        null,
        tag: 'Network',
        context: 'GET https://cdn.example.com/img.jpg?api_key=mykey',
      );

      final redacted = service.exportFormatted();
      expect(redacted, isNot(contains('supersecret123')));
      expect(redacted, isNot(contains('session=abc123')));
      expect(redacted, isNot(contains('cf_clearance=xyz')));
      expect(redacted, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(redacted, isNot(contains('token=leaked')));
      expect(redacted, isNot(contains('api_key=mykey')));
      expect(redacted, isNot(contains('/data/user/0/app.koma.reader/files/secret.db')));
      expect(redacted, contains('[redacted]'));
      expect(redacted, contains('[jwt]'));
      expect(redacted, contains('[path]'));
      expect(redacted, contains('package:koma/services/api.dart:42'));

      final raw = service.exportFormatted(redact: false);
      expect(raw, contains('supersecret123'));
    });
  });
}
