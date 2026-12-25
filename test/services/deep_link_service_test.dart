import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/app_keys.dart';
import 'package:koma/screens/extensions/extensions_screen.dart';
import 'package:koma/services/deep_link_service.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_repo_url.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('normalizeRepoUrl', () {
    test('keeps a well-formed repository URL', () {
      expect(
        normalizeRepoUrl('https://raw.githubusercontent.com/a/b/main/index.pb'),
        'https://raw.githubusercontent.com/a/b/main/index.pb',
      );
    });

    test('trims surrounding whitespace', () {
      expect(
        normalizeRepoUrl('  https://example.com/repo/index.json \n'),
        'https://example.com/repo/index.json',
      );
    });

    test('drops trailing slashes so one repository is one row', () {
      expect(
        normalizeRepoUrl('https://example.com/repo/index.pb/'),
        'https://example.com/repo/index.pb',
      );
      expect(
        normalizeRepoUrl('https://example.com/repo///'),
        'https://example.com/repo',
      );
    });

    test('accepts http as well as https', () {
      expect(
        normalizeRepoUrl('http://example.com/index.json'),
        'http://example.com/index.json',
      );
    });

    test('rejects non-web schemes', () {
      // A deep link is untrusted input: these are the payloads that must
      // never reach the repository list.
      expect(normalizeRepoUrl('javascript:alert(1)'), isNull);
      expect(normalizeRepoUrl('intent://scan/#Intent;end'), isNull);
      expect(normalizeRepoUrl('file:///sdcard/index.json'), isNull);
      expect(normalizeRepoUrl('ftp://example.com/index.json'), isNull);
    });

    test('rejects empty, relative, and hostless input', () {
      expect(normalizeRepoUrl(''), isNull);
      expect(normalizeRepoUrl('   '), isNull);
      expect(normalizeRepoUrl('example.com/index.json'), isNull);
      expect(normalizeRepoUrl('https://'), isNull);
      expect(normalizeRepoUrl('https://example.com/my repo/index.pb'), isNull);
    });

    test('canonicalizes scheme and host case while preserving path and query',
        () {
      expect(
        normalizeRepoUrl('HTTPS://Example.COM/Org/Repo/index.pb/'),
        'https://example.com/Org/Repo/index.pb',
      );
      expect(
        normalizeRepoUrl('https://example.com/repo/?v=1'),
        'https://example.com/repo?v=1',
      );
      expect(
        normalizeRepoUrl('https://example.com/index.pb?sig=abc/'),
        'https://example.com/index.pb?sig=abc/',
      );
    });
  });

  group('looksLikeRepoIndex', () {
    test('accepts the protobuf and json index formats', () {
      // .pb is the primary Mihon v2 format, not an afterthought.
      expect(looksLikeRepoIndex('https://x/repo/index.pb'), isTrue);
      expect(looksLikeRepoIndex('https://x/repo/index.min.json'), isTrue);
      expect(looksLikeRepoIndex('https://x/repo/index.json'), isTrue);
      expect(looksLikeRepoIndex('https://x/repo/INDEX.PB'), isTrue);
    });

    test('rejects a bare directory or an unrelated file', () {
      expect(looksLikeRepoIndex('https://x/repo'), isFalse);
      expect(looksLikeRepoIndex('https://x/repo/index.txt'), isFalse);
    });
  });

  group('decideRepoLink', () {
    test('a new http(s) repository is accepted and normalized', () {
      final decision = decideRepoLink(
        raw: '  https://example.com/repo/index.pb/ ',
        existing: const [],
      );

      expect(decision.action, RepoLinkAction.add);
      expect(decision.url, 'https://example.com/repo/index.pb');
      expect(decision.host, 'example.com');
    });

    test('a malformed link is rejected before any UI is shown', () {
      expect(
        decideRepoLink(raw: 'javascript:alert(1)', existing: const []).action,
        RepoLinkAction.invalid,
      );
    });

    test('an already-configured repository is a duplicate', () {
      final decision = decideRepoLink(
        raw: 'https://example.com/repo/index.pb',
        existing: const ['https://example.com/repo/index.pb'],
      );

      expect(decision.action, RepoLinkAction.duplicate);
    });

    test('a trailing slash on the stored row still counts as a duplicate', () {
      // Rows saved before normalization existed can carry a trailing slash;
      // the deep link must not add a second row for the same repository.
      final decision = decideRepoLink(
        raw: 'https://example.com/repo/index.pb',
        existing: const ['https://example.com/repo/index.pb/'],
      );

      expect(decision.action, RepoLinkAction.duplicate);
    });

    test('a different repository on the same host is not a duplicate', () {
      final decision = decideRepoLink(
        raw: 'https://example.com/other/index.pb',
        existing: const ['https://example.com/repo/index.pb'],
      );

      expect(decision.action, RepoLinkAction.add);
    });
  });

  group('MihonExtensionService.addRepository normalization', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('rejects duplicate when stored row has a trailing slash or mixed case',
        () async {
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [
          'HTTPS://Example.COM/repo/index.pb/',
        ],
      });
      final service = MihonExtensionService();
      await service.initialize();

      final added = await service.addRepository(
        'https://example.com/repo/index.pb',
      );

      expect(added, isFalse);
      expect(service.repositories, hasLength(1));
    });
  });

  group('DeepLinkService widget flow', () {
    const channelName = 'koma/test_deep_links';
    const testChannel = MethodChannel(channelName);

    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, null);
    });

    Widget buildHost() => MaterialApp(
          navigatorKey: rootNavigatorKey,
          theme: AppTheme.pureDark,
          home: const Scaffold(body: SizedBox.shrink()),
        );

    testWidgets(
        'cold-start init awaits extensions.initialize() so existing repos are not wiped',
        (tester) async {
      const existingRepo = 'https://example.com/repo/index.pb';
      SharedPreferences.setMockInitialValues({
        'mihon_extension_repos': [existingRepo],
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        if (call.method == 'consumeInitialAddRepo') {
          return '$existingRepo/';
        }
        return null;
      });

      final extensions = MihonExtensionService();
      final deepLinks = DeepLinkService(
        channel: testChannel,
        extensions: extensions,
      );

      await tester.pumpWidget(buildHost());
      await deepLinks.init();
      await tester.pumpAndSettle();

      // Must detect the already-persisted repository instead of prompting.
      expect(find.text('Add extension repository?'), findsNothing);
      expect(find.text('That repository is already added.'), findsOneWidget);
      expect(extensions.repositories, [existingRepo]);
    });

    testWidgets('confirming the dialog adds the repo and opens Discover',
        (tester) async {
      const repoUrl = 'https://example.com/repo/index.pb';
      final extensions = MihonExtensionService();
      final deepLinks = DeepLinkService(
        channel: testChannel,
        extensions: extensions,
      );

      await tester.pumpWidget(buildHost());
      unawaited(deepLinks.handleAddRepoUrl('$repoUrl/'));
      await tester.pumpAndSettle();

      expect(find.text('Add extension repository?'), findsOneWidget);
      expect(find.text('example.com'), findsOneWidget);

      await tester.tap(find.text('Add'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(extensions.repositories, [repoUrl]);
      final screen = tester.widget<ExtensionsScreen>(
        find.byType(ExtensionsScreen),
      );
      expect(screen.initialTab, 1);
    });

    testWidgets('cancelling the dialog does not add the repository',
        (tester) async {
      final extensions = MihonExtensionService();
      final deepLinks = DeepLinkService(
        channel: testChannel,
        extensions: extensions,
      );

      await tester.pumpWidget(buildHost());
      unawaited(
        deepLinks.handleAddRepoUrl('https://example.com/repo/index.pb'),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(extensions.repositories, isEmpty);
      expect(find.byType(ExtensionsScreen), findsNothing);
    });

    testWidgets('overlapping deep links serialize instead of stacking dialogs',
        (tester) async {
      final extensions = MihonExtensionService();
      final deepLinks = DeepLinkService(
        channel: testChannel,
        extensions: extensions,
      );

      await tester.pumpWidget(buildHost());
      // Fire the same URL twice and a distinct second URL while dialog 1 is open.
      unawaited(deepLinks.handleAddRepoUrl('https://first.example/index.pb'));
      unawaited(deepLinks.handleAddRepoUrl('https://first.example/index.pb/'));
      unawaited(deepLinks.handleAddRepoUrl('https://second.example/index.pb'));
      await tester.pumpAndSettle();

      // Only one dialog is open at a time, showing the first host.
      expect(find.text('Add extension repository?'), findsOneWidget);
      expect(find.text('first.example'), findsOneWidget);
      expect(find.text('second.example'), findsNothing);

      // Dismiss the first dialog; the second queued link now prompts cleanly.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Add extension repository?'), findsOneWidget);
      expect(find.text('second.example'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Add extension repository?'), findsNothing);
    });

    test('OAuth callback stream delivers live callbacks and buffers when no listener is active', () async {
      final deepLinks = DeepLinkService(
        channel: testChannel,
        extensions: MihonExtensionService(),
      );

      // Buffered when no listener is attached yet.
      await deepLinks.handleOAuthCallbackUrl('koma://mal?code=buffered_1');
      final consumed = deepLinks.consumeBufferedOAuthCallback(
        (uri) => uri.scheme == 'koma' && uri.host == 'mal',
      );
      expect(consumed?.queryParameters['code'], 'buffered_1');
      // Consumed once only.
      expect(
        deepLinks.consumeBufferedOAuthCallback((_) => true),
        isNull,
      );

      // Live delivery when a listener is subscribed.
      final received = <Uri>[];
      final sub = deepLinks.oauthCallbacks.listen(received.add);
      addTearDown(sub.cancel);
      await deepLinks.handleOAuthCallbackUrl('koma://mal?code=live_2');
      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(1));
      expect(received.single.queryParameters['code'], 'live_2');
    });
  });
}
