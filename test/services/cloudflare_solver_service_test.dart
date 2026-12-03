import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/cloudflare_clearance.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('test/koma-cloudflare');
  late MihonExtensionService service;

  setUp(() {
    MihonExtensionService.debugMockAndroid = true;
    service = MihonExtensionService(channel: channel);
  });

  tearDown(() {
    MihonExtensionService.debugMockAndroid = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  void reply(Object? value) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => value);
  }

  group('clearanceFromCookieHeader', () {
    test('extracts cf_clearance from a cookie header', () {
      expect(
        clearanceFromCookieHeader('__cf_bm=x; cf_clearance=abc123; session=y'),
        'abc123',
      );
    });

    test('is case-insensitive on the cookie name but keeps the value', () {
      expect(
        clearanceFromCookieHeader('CF_Clearance=MiXeD'),
        'MiXeD',
      );
    });

    test('returns null for missing, empty, or malformed headers', () {
      expect(clearanceFromCookieHeader(null), isNull);
      expect(clearanceFromCookieHeader(''), isNull);
      expect(clearanceFromCookieHeader('cf_clearance='), isNull);
      expect(clearanceFromCookieHeader('other=1'), isNull);
      expect(clearanceFromCookieHeader('garbage'), isNull);
    });
  });

  group('isFreshClearance', () {
    test('a changed non-empty value is fresh', () {
      expect(isFreshClearance('old', 'new'), isTrue);
      expect(isFreshClearance(null, 'new'), isTrue);
    });

    test('the same value is not fresh: a challenge rejected it', () {
      expect(isFreshClearance('same', 'same'), isFalse);
    });

    test('an absent value is never fresh', () {
      expect(isFreshClearance('old', null), isFalse);
      expect(isFreshClearance('old', ''), isFalse);
    });
  });

  test('solveCloudflare passes url + UA + source and maps the full verdict',
      () async {
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      seen = call;
      return {
        'solved': true,
        'reason': 'cf_clearance minted',
        'interactive': false,
      };
    });

    final result = await service.solveCloudflare(
      'https://example.com/chapter/1',
      userAgent: 'Koma UA',
      sourceId: '42',
    );

    expect(result.solved, isTrue);
    expect(result.reason, 'cf_clearance minted');
    expect(result.interactive, isFalse);
    expect(seen?.method, 'solveCloudflare');
    final args = seen!.arguments as Map;
    expect(args['url'], 'https://example.com/chapter/1');
    expect(args['userAgent'], 'Koma UA');
    expect(args['sourceId'], '42');
  });

  test('solveCloudflare reports an interactive challenge', () async {
    reply({
      'solved': false,
      'reason': 'interactive challenge',
      'interactive': true,
    });

    final result = await service.solveCloudflare('https://example.com');
    expect(result.solved, isFalse);
    expect(result.interactive, isTrue);
    expect(result.reason, 'interactive challenge');
  });

  test('solveCloudflare treats an unsolved challenge as a normal result',
      () async {
    reply({'solved': false, 'reason': 'challenge not cleared within 12000ms'});

    final result = await service.solveCloudflare('https://example.com');
    expect(result.solved, isFalse);
    expect(result.reason, contains('not cleared'));
  });

  test('solveCloudflare swallows a platform error and reports unsolved',
      () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'METHOD_ERROR', message: 'boom');
    });

    final result = await service.solveCloudflare('https://example.com');
    expect(result.solved, isFalse);
    expect(result.reason, isNotEmpty);
  });

  test('finalizeWebViewSolve passes the previous value and the UA', () async {
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      seen = call;
      return {'solved': true, 'userAgent': 'Koma UA'};
    });

    final solved = await service.finalizeWebViewSolve(
      'https://example.com/chapter/1',
      previousClearance: 'old',
      userAgent: 'Koma UA',
    );

    expect(solved, isTrue);
    expect(seen?.method, 'finalizeWebViewSolve');
    final args = seen!.arguments as Map;
    expect(args['url'], 'https://example.com/chapter/1');
    expect(args['previousClearance'], 'old');
    expect(args['userAgent'], 'Koma UA');
  });

  test('finalizeWebViewSolve treats a missing clearance as unsolved',
      () async {
    reply({'solved': false, 'userAgent': null});
    expect(
      await service.finalizeWebViewSolve('https://example.com'),
      isFalse,
    );
  });

  test('getCookieHeader returns the native jar value for the URL', () async {
    MethodCall? seen;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      seen = call;
      return 'cf_clearance=abc; __cf_bm=xyz';
    });

    expect(await service.getCookieHeader('https://example.com'),
        'cf_clearance=abc; __cf_bm=xyz');
    expect(seen?.method, 'getCookieHeader');
    expect((seen?.arguments as Map)['url'], 'https://example.com');
  });

  test('channel timeouts include the Cloudflare methods', () {
    expect(MihonExtensionService.channelTimeouts['solveCloudflare'],
        Duration(seconds: 35));
    expect(MihonExtensionService.channelTimeouts['finalizeWebViewSolve'],
        Duration(seconds: 15));
    expect(MihonExtensionService.channelTimeouts['getCookieHeader'],
        Duration(seconds: 20));
  });
}
