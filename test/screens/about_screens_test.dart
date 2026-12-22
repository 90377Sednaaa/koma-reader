import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/screens/profile/about_screen.dart';
import 'package:koma/screens/profile/open_source_licenses_screen.dart';
import 'package:koma/screens/profile/privacy_policy_screen.dart';
import 'package:koma/services/app_update_service.dart';
import 'package:koma/services/app_version_service.dart';
import 'package:koma/services/open_source_licenses_service.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/koma_vector_logo.dart';

void main() {
  testWidgets('AboutScreen copies version, checks updates, and launches GitHub links',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    String? clipboardText;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>;
        clipboardText = args['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final launchedUrls = <Uri>[];
    final mockDio = Dio()
      ..interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: {
              'tag_name': 'v99.0.0',
              'name': 'Koma v99.0.0',
              'body': '- Added awesome update',
              'html_url':
                  'https://github.com/90377Sednaaa/koma/releases/tag/v99.0.0',
              'published_at': '2026-11-28T00:00:00Z',
              'assets': [
                {
                  'name': 'koma-arm64-v8a-release.apk',
                  'browser_download_url':
                      'https://github.com/90377Sednaaa/koma/releases/download/v99.0.0/koma-arm64-v8a-release.apk',
                },
              ],
            },
          ));
        },
      ));

    final updateService = AppUpdateService(
      dio: mockDio,
      repoSlug: '90377Sednaaa/koma',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: AboutScreen(
          updateService: updateService,
          versionService: AppVersionService.instance,
          launchExternalUrl: (uri) async {
            launchedUrls.add(uri);
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('About'), findsOneWidget);
    expect(find.byType(KomaVectorLogo), findsOneWidget);
    expect(find.text(AppVersionService.instance.aboutVersionLabel), findsOneWidget);

    // Copy version
    await tester.tap(find.text('Version'));
    await tester.pump();
    expect(
      clipboardText,
      'Koma ${AppVersionService.instance.aboutVersionLabel}',
    );
    expect(find.text('Copied version to clipboard'), findsOneWidget);

    // What's new opens summarized changelog dialog in-app with GitHub fallback
    await tester.tap(find.text("What's new"));
    await tester.pumpAndSettle();
    expect(
      find.text("What's new in v${AppVersionService.instance.version}"),
      findsOneWidget,
    );
    expect(find.text('Added awesome update'), findsOneWidget);
    await tester.tap(find.text('GitHub'));
    await tester.pump();
    expect(
      launchedUrls.last.toString(),
      'https://github.com/90377Sednaaa/koma/releases/tag/v99.0.0',
    );
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    // Footer GitHub links
    await tester.tap(find.byTooltip('GitHub'));
    await tester.pump();
    expect(launchedUrls.last.toString(), 'https://github.com/90377Sednaaa/koma');

    await tester.tap(find.byTooltip('Releases'));
    await tester.pump();
    expect(
      launchedUrls.last.toString(),
      'https://github.com/90377Sednaaa/koma/releases',
    );

    await tester.tap(find.byTooltip('Issues'));
    await tester.pump();
    expect(
      launchedUrls.last.toString(),
      startsWith('https://github.com/90377Sednaaa/koma/issues/new'),
    );

    await tester.tap(find.text('Report a bug'));
    await tester.pump();
    expect(
      launchedUrls.last.queryParameters['template'],
      'bug_report.yml',
    );

    // Check for updates opens update dialog with summarized changelog
    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();
    expect(find.text('Update available (v99.0.0)'), findsOneWidget);
    expect(find.text('Added awesome update'), findsOneWidget);

    await tester.tap(find.text('Download'));
    await tester.pumpAndSettle();
    expect(
      launchedUrls.last.toString(),
      contains('koma-arm64-v8a-release.apk'),
    );
  });

  testWidgets('OpenSourceLicensesScreen renders list, searches, and shows full text',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    const mockLicenses = [
      LibraryLicenseInfo(
        name: 'OkHttp & OkHttp Brotli',
        version: '5.0.0-alpha.14',
        author: 'Square, Inc.',
        licenseName: 'Apache License 2.0',
        licenseText: 'Apache License Version 2.0 full text',
      ),
      LibraryLicenseInfo(
        name: 'Jsoup',
        version: '1.23.1',
        author: 'Jonathan Hedley',
        licenseName: 'MIT License',
        licenseText: 'MIT full license body',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: OpenSourceLicensesScreen(
          loader: () async => mockLicenses,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Open source licenses'), findsOneWidget);
    expect(find.text('OkHttp & OkHttp Brotli'), findsOneWidget);
    expect(find.text('5.0.0-alpha.14'), findsOneWidget);
    expect(find.text('Square, Inc.'), findsOneWidget);
    expect(find.text('Apache License 2.0'), findsOneWidget);
    expect(find.text('Jsoup'), findsOneWidget);

    // Search filters list
    await tester.tap(find.byTooltip('Search libraries'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Jsoup');
    await tester.pumpAndSettle();

    final listJsoup = find.descendant(
      of: find.byType(ListView),
      matching: find.text('Jsoup'),
    );
    expect(listJsoup, findsOneWidget);
    expect(find.text('OkHttp & OkHttp Brotli'), findsNothing);

    // Tap opens license detail dialog
    await tester.tap(listJsoup);
    await tester.pumpAndSettle();
    expect(find.text('MIT full license body'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('PrivacyPolicyScreen renders clearly in dark and light themes',
      (tester) async {
    for (final theme in [AppTheme.pureDark, AppTheme.light]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const PrivacyPolicyScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Privacy policy'), findsOneWidget);
      expect(find.text('Overview'), findsOneWidget);
      expect(find.text('Data stored on your device'), findsOneWidget);
      expect(find.text('Account & cloud sync'), findsNothing);
      expect(find.text('Third-party extensions & metadata'), findsOneWidget);
      expect(find.text('App update checks'), findsOneWidget);
      expect(find.text('Crash & diagnostic logs'), findsOneWidget);
      expect(find.text('Your controls'), findsOneWidget);
      expect(find.text('Changes to this policy'), findsOneWidget);
    }
  });

  testWidgets('Full-screen update page renders grouped Markdown headings and Skip this version',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final mockDio = Dio()
      ..interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: {
              'tag_name': 'v99.1.0',
              'name': 'Koma v99.1.0',
              'body': '## What\'s Changed\n\n### Added\n- **New reader** mode with `120Hz` glide\n\n### Fixed\n- Fixed crash on launch',
              'html_url':
                  'https://github.com/90377Sednaaa/koma/releases/tag/v99.1.0',
              'published_at': '2026-12-08T00:00:00Z',
              'assets': const [],
            },
          ));
        },
      ));

    final updateService = AppUpdateService(
      dio: mockDio,
      repoSlug: '90377Sednaaa/koma',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: AboutScreen(
          updateService: updateService,
          versionService: AppVersionService.instance,
          launchExternalUrl: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Check for updates'));
    await tester.pumpAndSettle();

    expect(find.text('Update available (v99.1.0)'), findsOneWidget);
    expect(find.text('Added'), findsOneWidget);
    expect(find.text('Fixed'), findsOneWidget);
    expect(find.text('Fixed crash on launch'), findsOneWidget);
    expect(find.byKey(const ValueKey('update_skip_version_button')), findsOneWidget);

    // Tapping Skip this version opens confirmation dialog.
    await tester.tap(find.byKey(const ValueKey('update_skip_version_button')));
    await tester.pumpAndSettle();
    expect(find.text('Skip v99.1.0?'), findsOneWidget);
    await tester.tap(find.text('Skip version'));
    await tester.pumpAndSettle();
    expect(find.text('Update available (v99.1.0)'), findsNothing);
  });
}
