import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/screens/profile/reader_settings_screen.dart';
import 'package:koma/screens/profile/settings_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';

/// One source so CatalogProvider.primarySource (read by the Primary
/// source tile) has an instance to return.
class _FakeSource extends ChapterSource {
  @override
  String get id => 'sample_ext';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'se';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
      {Map<String, dynamic> extraParams = const {}}) async {
    return const [];
  }
  @override
  Future<SourceFeedPage> discover(
      {int page = 1,
      SourceFeed feed = SourceFeed.latest,
      Map<String, dynamic> extraParams = const {}}) async {
    return const SourceFeedPage.empty();
  }
}

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>(
        create: (_) => BookmarkProvider(
            store: BookmarkStore.inMemory(),
            localProgress: LocalProgressStore()),
      ),
      ChangeNotifierProvider<CatalogProvider>(
        create: (_) => CatalogProvider(chapterSources: [_FakeSource()]),
      ),
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(),
      ),
    ],
    child: const MaterialApp(home: ProfileScreen()),
  ));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(find.text('Settings'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  expect(find.byType(SettingsScreen), findsOneWidget);
}

void main() {
  testWidgets('Reader settings tile shows the stored global default inside Settings',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});
    await _pump(tester);
    await _openSettings(tester);

    expect(find.text('Reader settings'), findsOneWidget);
    expect(find.text('Vertical scroll'), findsOneWidget);
  });

  testWidgets('opening Reader settings page lets user change mode and display prefs',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester);
    await _openSettings(tester);

    await tester.tap(find.text('Reader settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byType(ReaderSettingsScreen), findsOneWidget);
    expect(find.text('DEFAULT READING MODE'), findsOneWidget);
    expect(find.text('LAYOUT & SCALING'), findsOneWidget);

    await tester.tap(find.text('Vertical scroll'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('reader_mode'), 'vertical');

    // Return to Settings -> subtitle refreshes to Vertical scroll
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(ReaderSettingsScreen), findsNothing);
    expect(find.text('Vertical scroll'), findsOneWidget);
  });

  testWidgets('defaults to Left to right when nothing is stored',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pump(tester);
    await _openSettings(tester);

    expect(find.text('Reader settings'), findsOneWidget);
    expect(find.text('Left to right'), findsOneWidget);
  });

  testWidgets('Global Incognito toggle appears on Profile hub and updates service',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await MihonExtensionService.instance.setGlobalIncognito(false);
    addTearDown(() => MihonExtensionService.instance.setGlobalIncognito(false));
    await _pump(tester);

    expect(find.text('KOMA UNFOLD'), findsOneWidget);
    expect(find.text('Incognito mode'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Data & storage'), findsOneWidget);

    await tester.tap(find.text('Incognito mode'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(MihonExtensionService.instance.globalIncognito, isTrue);
  });
}
