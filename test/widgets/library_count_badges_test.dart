import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/downloaded_badge.dart';

class _FakeDownloadStore implements DownloadStore {
  _FakeDownloadStore(this._counts);
  final Map<String, int> _counts;

  @override
  int chapterCount(String bookmarkKey) => _counts[bookmarkKey] ?? 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeDownloadService extends ChangeNotifier implements DownloadService {
  _FakeDownloadService(this.store);

  @override
  final DownloadStore store;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  Widget wrap(Widget child, {Map<String, int> downloads = const {}}) {
    return ChangeNotifierProvider<DownloadService?>.value(
      value: _FakeDownloadService(_FakeDownloadStore(downloads)),
      child: MaterialApp(
        theme: AppTheme.buildTheme(
          preset: AppThemePreset.midnightDusk,
          brightness: Brightness.dark,
        ),
        home: Scaffold(body: Center(child: child)),
      ),
    );
  }

  testWidgets('renders joined squircle [downloaded | unread] with Midnight Dusk contrast',
      (tester) async {
    await tester.pumpWidget(
      wrap(
        const LibraryCountBadges(
          bookmarkKey: 'wc:berserk',
          unreadCount: 14,
          showDownloaded: true,
          showUnread: true,
        ),
        downloads: const {'wc:berserk': 5},
      ),
    );

    expect(find.byKey(const ValueKey('library-dl-badge-wc:berserk')), findsOneWidget);
    expect(find.byKey(const ValueKey('library-unread-badge-wc:berserk')), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('14'), findsOneWidget);

    // Midnight Dusk secondary is yellow (#FFD54F), so text ink must be dark.
    final dlText = tester.widget<Text>(find.text('5'));
    expect(dlText.style?.color, const Color(0xFF101216));
  });

  testWidgets('hides cleanly when selectionMode is active or both counts are zero',
      (tester) async {
    await tester.pumpWidget(
      wrap(
        const LibraryCountBadges(
          bookmarkKey: 'wc:empty',
          unreadCount: 0,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('library-count-badge-wc:empty')), findsNothing);

    await tester.pumpWidget(
      wrap(
        const LibraryCountBadges(
          bookmarkKey: 'wc:sel',
          unreadCount: 10,
          selectionMode: true,
        ),
        downloads: const {'wc:sel': 3},
      ),
    );
    expect(find.byKey(const ValueKey('library-count-badge-wc:sel')), findsNothing);
  });
}
