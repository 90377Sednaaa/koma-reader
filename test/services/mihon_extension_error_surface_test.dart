import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';

/// The native host reports a failed browse/filter call INSIDE the reply payload
/// (it answers with an empty page so the platform channel itself cannot throw).
/// These tests pin the Dart half of that contract: the reason must survive all
/// the way to `lastError` / `MihonFilterFetch.error`, because otherwise the UI
/// shows "No titles found" for a broken extension.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/koma-mihon-error-surface');

  late MihonExtensionService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SharedPreferences.getInstance();
    MihonExtensionService.instance =
        MihonExtensionService(channel: const MethodChannel('test/unused'));
    service = MihonExtensionService(channel: channel);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    MihonExtensionService.instance = MihonExtensionService();
  });

  void mock(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, handler);
  }

  test('getFilters returns the native error alongside the (empty) list',
      () async {
    mock((call) async {
      if (call.method == 'getFilters') {
        return <String, Object?>{
          'filters': <Object?>[],
          'error': 'IllegalStateException: filter list exploded',
        };
      }
      return null;
    });

    final fetch = await service.getFilters('42');
    expect(fetch.filters, isEmpty);
    expect(fetch.hasError, isTrue);
    expect(fetch.error, contains('IllegalStateException'));
  });

  test('getFilters still accepts the legacy bare-list payload', () async {
    mock((call) async {
      if (call.method == 'getFilters') {
        return <Object?>[
          <String, Object?>{
            'type': 'checkBox',
            'name': 'Completed',
            'state': false,
          },
        ];
      }
      return null;
    });

    final fetch = await service.getFilters('42');
    expect(fetch.error, isNull);
    expect(fetch.filters, hasLength(1));
  });

  test('discover exposes the native reason instead of an empty shelf', () async {
    mock((call) async {
      if (call.method == 'getPopular') {
        return <String, Object?>{
          'entries': <Object?>[],
          'hasMore': false,
          'error': 'HttpException: 403 Cloudflare challenge',
        };
      }
      return null;
    });

    final adapter = MihonSourceAdapter(
      sourceId: '42',
      sourceName: 'Example Source',
      baseUrl: 'https://source_alpha.com',
      service: service,
    );

    final page = await adapter.discover();
    expect(page.entries, isEmpty);
    expect(adapter.lastError, contains('403 Cloudflare challenge'));
  });

  test('discover clears lastError when the next call succeeds', () async {
    var fail = true;
    mock((call) async {
      if (call.method == 'getPopular') {
        if (fail) {
          return <String, Object?>{
            'entries': <Object?>[],
            'hasMore': false,
            'error': 'boom',
          };
        }
        return <String, Object?>{
          'entries': <Object?>[],
          'hasMore': false,
        };
      }
      return null;
    });

    final adapter = MihonSourceAdapter(
      sourceId: '42',
      sourceName: 'Example Source',
      baseUrl: 'https://source_alpha.com',
      service: service,
    );

    await adapter.discover();
    expect(adapter.lastError, 'boom');

    fail = false;
    await adapter.discover();
    expect(adapter.lastError, isNull);
  });

  test('searchPage exposes the native reason', () async {
    mock((call) async {
      if (call.method == 'search') {
        return <String, Object?>{
          'entries': <Object?>[],
          'hasMore': false,
          'error': 'NullPointerException: filters',
        };
      }
      return null;
    });

    final adapter = MihonSourceAdapter(
      sourceId: '42',
      sourceName: 'Asura Scans',
      baseUrl: 'https://asuracomic.net',
      service: service,
    );

    await adapter.searchPage('solo');
    expect(adapter.lastError, contains('NullPointerException'));
  });

  test('describeFailure names timeouts and platform errors', () {
    expect(
      MihonExtensionService.describeFailure(PlatformException(
        code: 'CRASH',
        message: 'Bytecode error',
      )),
      'Bytecode error',
    );
    expect(
      MihonExtensionService.describeFailure(PlatformException(code: 'CRASH')),
      'CRASH',
    );
    expect(
      MihonExtensionService.describeFailure(
        TimeoutException('slow', const Duration(seconds: 8)),
      ),
      contains('8s'),
    );
  });
}
