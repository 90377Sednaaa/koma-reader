import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';

class _FakeSource extends ChapterSource {
  @override
  String get id => 'sample_ext';
  @override
  String get name => 'Sample Extension';
  @override
  String get keyPrefix => 'se';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];
  @override
  Future<List<SourceEntry>> search(String query,
          {Map<String, dynamic> extraParams = const {}}) async =>
      [];
  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();
  @override
  Future<List<Chapter>> chapters(SourceEntry e) async => const [];
  @override
  Future<List<String>> pages(Chapter c) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry e) async => e;
}

void main() {
  test('kKomaVersion reflects current pubspec version', () async {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(r'^version:\s*(\d+)\.(\d+)\.(\d+)', multiLine: true)
        .firstMatch(pubspec);
    expect(match, isNotNull, reason: 'pubspec.yaml must declare a version');
    final v =
        '${match!.group(1)}.${match.group(2)}.${match.group(3)} - Stable';
    expect(kKomaVersion, v);
  });

  testWidgets('About Koma navigates to Mihon-style About screen', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});

    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: LocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [_FakeSource()]);
    final theme = ThemeProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: theme),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: const ProfileScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final aboutTile = find.text('About Koma');
    expect(aboutTile, findsOneWidget);
    expect(find.text('v$kKomaVersion'), findsOneWidget);

    await tester.ensureVisible(aboutTile);
    await tester.tap(aboutTile);
    await tester.pumpAndSettle();

    expect(find.text('About'), findsOneWidget);
    expect(find.text('Version'), findsOneWidget);
    expect(find.text('Check for updates'), findsOneWidget);
    expect(find.text("What's new"), findsOneWidget);
    expect(find.text('Report a bug'), findsOneWidget);
    expect(find.text('Open source licenses'), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);
  });
}
