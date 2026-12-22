import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/profile/categories_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/theme/app_theme.dart';

class _NoOpFirestoreService implements BookmarkStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget buildApp(BookmarkProvider provider) {
    return ChangeNotifierProvider<BookmarkProvider>.value(
      value: provider,
      child: MaterialApp(
        theme: AppTheme.buildTheme(
          preset: AppThemePreset.midnightDusk,
          brightness: Brightness.dark,
        ),
        home: const CategoriesScreen(),
      ),
    );
  }

  testWidgets('empty state, add via FAB, rename, reorder, and delete', (tester) async {
    final provider = BookmarkProvider(
      uid: 'u1',
      store: _NoOpFirestoreService(),
    );
    await provider.ensureLocalProgressLoaded();

    await tester.pumpWidget(buildApp(provider));
    await tester.pumpAndSettle();

    expect(find.text('No categories yet'), findsOneWidget);
    expect(find.byKey(const Key('categories_add_fab')), findsOneWidget);

    // Add first category via FAB
    await tester.tap(find.byKey(const Key('categories_add_fab')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Action');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();

    expect(find.text('Action'), findsOneWidget);
    expect(find.text('0 titles'), findsOneWidget);

    // Add second category and verify custom reorder persists
    await provider.addCategory('Favorites');
    await tester.pumpAndSettle();
    expect(provider.categoryNames, ['Action', 'Favorites']);

    await provider.reorderCategories(0, 1);
    await tester.pumpAndSettle();
    expect(provider.categoryNames, ['Favorites', 'Action']);

    // Rename Action -> Sci-Fi
    await tester.tap(find.byKey(const ValueKey('category-rename-Action')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Sci-Fi');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(provider.categoryNames, ['Favorites', 'Sci-Fi']);
    expect(find.text('Sci-Fi'), findsOneWidget);

    // Delete Sci-Fi
    await tester.tap(find.byKey(const ValueKey('category-delete-Sci-Fi')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(provider.categoryNames, ['Favorites']);
    expect(find.text('Sci-Fi'), findsNothing);
  });

  test('ordered categories merge with bookmark-assigned categories and persist', () async {
    final provider = BookmarkProvider(
      uid: 'u2',
      store: _NoOpFirestoreService(),
    );
    await provider.ensureLocalProgressLoaded();
    await provider.addCategory('Reading Now');
    await provider.addCategory('Favorites');
    await provider.reorderCategories(1, 0);
    expect(provider.categoryNames, ['Favorites', 'Reading Now']);

    // Simulate a fresh provider reloading from SharedPreferences.
    final reloaded = BookmarkProvider(
      uid: 'u2',
      store: _NoOpFirestoreService(),
    );
    await reloaded.ensureLocalProgressLoaded();
    expect(reloaded.categoryNames, ['Favorites', 'Reading Now']);

    // Bookmark-assigned category not yet in custom list appends cleanly.
    await reloaded.restoreBookmarks([
      Bookmark(
        key: 'wc:test',
        malId: 1,
        title: 'Test',
        coverUrl: '',
        sourceId: 'source_alpha',
        sourceKey: 'test',
        categories: const ['SourceBeta Picks'],
        updatedAt: DateTime(2026),
      ),
    ]);
    expect(
      reloaded.categoryNames,
      ['Favorites', 'Reading Now', 'SourceBeta Picks'],
    );
  });
}
