import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/services/crash_log_service.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/koma-mihon-safety');

  late MihonExtensionService service;
  late CrashLogService crashLogService;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    crashLogService = CrashLogService(prefs: prefs);
    CrashLogService.instance = crashLogService;

    service = MihonExtensionService(channel: channel);
    MihonExtensionService.setInstanceForTesting(service);
  });

  tearDown(() {
    MihonExtensionService.setInstanceForTesting(MihonExtensionService());
  });

  test('search catches PlatformException, logs to CrashLogService, and returns empty map', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'search') {
        throw PlatformException(code: 'SOURCE_NOT_FOUND', message: 'Failed to load dex');
      }
      return null;
    });

    final result = await service.search('12345', 'Solo');
    expect(result['entries'], isEmpty);
    expect(result['hasMore'], isFalse);

    // Error was recorded in CrashLogService
    expect(crashLogService.logs, isNotEmpty);
    expect(crashLogService.logs.first.context, contains('search'));
    expect(crashLogService.logs.first.message, contains('SOURCE_NOT_FOUND'));
  });

  test('getPopular records error to CrashLogService and rethrows for UI Retry view', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getPopular') {
        throw PlatformException(code: 'NETWORK_ERROR', message: 'Timeout');
      }
      return null;
    });

    await expectLater(() => service.getPopular('12345'), throwsA(isA<PlatformException>()));
    expect(crashLogService.logs.any((l) => (l.context ?? '').contains('getPopular')), isTrue);
  });

  test('getFilters records error to CrashLogService and rethrows for in-sheet Retry view', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getFilters') {
        throw PlatformException(code: 'CRASH', message: 'Bytecode error');
      }
      return null;
    });

    await expectLater(() => service.getFilters('12345'), throwsA(isA<PlatformException>()));
    expect(crashLogService.logs.any((l) => (l.context ?? '').contains('getFilters')), isTrue);
  });

  test('getChapters typed native failure throws the reason instead of swallowing it', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getChapters') {
        throw PlatformException(code: 'HTTP_403', message: 'Cloudflare');
      }
      return null;
    });

    // A typed native failure is a normal source failure: the reason crosses
    // the boundary (the detail Retry / reader error states render it) and
    // no junk crash-log row is written for it.
    await expectLater(
      () => service.getChapters('12345', 'https://example.com/manga'),
      throwsA(isA<MihonSourceCallException>()
          .having((e) => e.message, 'message', 'Cloudflare')),
    );
    expect(
      crashLogService.logs.any((l) => (l.context ?? '').contains('getChapters')),
      isFalse,
    );
  });

  test('getChapters unexpected fault is still logged and degrades to an empty list', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getChapters') {
        // A malformed native reply fails the List cast - a genuine bug,
        // not a source failure.
        return {'entries': [], 'hasMore': false};
      }
      return null;
    });

    final result = await service.getChapters('12345', 'https://example.com/manga');
    expect(result, isEmpty);

    expect(crashLogService.logs.any((l) => (l.context ?? '').contains('getChapters')), isTrue);
  });
}
