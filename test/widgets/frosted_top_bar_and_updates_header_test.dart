import 'package:flutter_test/flutter_test.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/extensions/extensions_screen.dart';
import 'package:koma/screens/integrations/integrations_screen.dart';
import 'package:koma/screens/library/library_screen.dart';
import 'package:koma/screens/profile/data_storage_screen.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/screens/profile/settings_screen.dart';
import 'package:koma/screens/updates/updates_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/local_source.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/app_top_bar.dart';
import 'package:koma/widgets/glass/koma_frosted_top_bar.dart';
import 'package:koma/widgets/shell_metrics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrapApp(Widget home) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>(
        create: (_) => BookmarkProvider(
          store: BookmarkStore.inMemory(),
          localProgress: LocalProgressStore(),
        ),
      ),
      ChangeNotifierProvider<CatalogProvider>(
        create: (_) => CatalogProvider(chapterSources: [LocalSource()]),
      ),
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(),
      ),
      ChangeNotifierProvider<TrackerProvider>(
        create: (_) => TrackerProvider(),
      ),
      ChangeNotifierProvider<UpdatesProvider>(
        create: (_) => UpdatesProvider(),
      ),
    ],
    child: MaterialApp(home: home),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
      'Embedded Updates top bar matches Library title left alignment and universal 56dp app bar height',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    expect(kKomaAppBarHeight, 56.0);
    expect(AppTheme.pureDark.appBarTheme.toolbarHeight, kKomaAppBarHeight);

    await tester.pumpWidget(_wrapApp(const LibraryScreen()));
    await tester.pump(const Duration(milliseconds: 100));
    final libraryTitleRect = tester.getRect(find.text('Library').first);

    await tester.pumpWidget(_wrapApp(const UpdatesScreen(embedded: true)));
    await tester.pump(const Duration(milliseconds: 100));
    final updatesTitleRect = tester.getRect(find.text('Updates').first);
    final updatesBarRect =
        tester.getRect(find.byKey(const ValueKey('updates_embedded_top_bar')));

    expect(updatesTitleRect.left, closeTo(libraryTitleRect.left, 0.5));
    expect(updatesTitleRect.left, greaterThanOrEqualTo(19.5));
    expect(updatesBarRect.height, closeTo(kKomaAppBarHeight, 0.5));

    // Pushed AppTopBar shares the exact same universal 56dp height.
    await tester.pumpWidget(_wrapApp(const SettingsScreen()));
    await tester.pumpAndSettle();
    final appTopBarRect = tester.getRect(find.byType(AppTopBar));
    expect(appTopBarRect.height, closeTo(kKomaAppBarHeight, 0.5));
  });

  testWidgets(
      'Profile subpages mount KomaFrostedTopBar and frost on scroll while ExtensionsScreen stays unfrosted',
      (tester) async {
    tester.view.physicalSize = const Size(390, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Settings screen: no BackdropFilter at rest, frosted BackdropFilter on scroll.
    await tester.pumpWidget(_wrapApp(const SettingsScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(KomaFrostedTopBar), findsOneWidget);
    expect(
      find.byKey(const ValueKey('koma_frosted_top_bar_backdrop')),
      findsNothing,
    );

    await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('koma_frosted_top_bar_backdrop')),
      findsOneWidget,
    );

    // Integrations screen uses KomaFrostedTopBar and frosts on scroll.
    await tester.pumpWidget(_wrapApp(const IntegrationsScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(KomaFrostedTopBar), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('koma_frosted_top_bar_backdrop')),
      findsOneWidget,
    );

    // Data & Storage uses KomaFrostedTopBar.
    await tester.pumpWidget(_wrapApp(const DataStorageScreen()));
    await tester.pumpAndSettle();
    expect(find.byType(KomaFrostedTopBar), findsOneWidget);

    // Profile pushed screen uses KomaFrostedTopBar and frosts on scroll.
    await tester.pumpWidget(_wrapApp(const ProfileScreen(embedded: false)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(KomaFrostedTopBar), findsOneWidget);
    await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -180));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      find.byKey(const ValueKey('koma_frosted_top_bar_backdrop')),
      findsOneWidget,
    );

    // ExtensionsScreen explicitly excluded from frosted top bar.
    tester.view.physicalSize = const Size(480, 800);
    await tester.pumpWidget(_wrapApp(const ExtensionsScreen()));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(KomaFrostedTopBar), findsNothing);
  });
}
