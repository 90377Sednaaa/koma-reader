import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/integrations/integrations_screen.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/local_source.dart';
import 'package:koma/widgets/koma_vector_logo.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Profile banner renders centered identity + stats and navigates to IntegrationsScreen on tap', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MultiProvider(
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
        ],
        child: const MaterialApp(home: ProfileScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    final banner = find.byKey(const ValueKey('profile_identity_banner'));
    expect(banner, findsOneWidget);
    expect(find.byType(KomaVectorLogo), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('In progress'), findsOneWidget);

    await tester.tap(banner);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byType(IntegrationsScreen), findsOneWidget);
  });
}
