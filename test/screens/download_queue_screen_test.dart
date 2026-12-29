import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/screens/profile/download_queue_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/theme/app_theme.dart';

class _FakeSource extends ChapterSource {
  @override
  String get id => 'fakesource';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'fs';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [];

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      ['https://example.com/1.jpg', 'https://example.com/2.jpg'];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();
}

const _entry = SourceEntry(
    sourceId: 'fakesource', key: 'S1', title: 'Solo Leveling', coverUrl: '');

Chapter _chapter(String id, double num) =>
    Chapter(id: id, number: num, title: '');

void main() {
  late Directory root;
  late DownloadStore store;
  late _FakeSource source;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('dl_queue_screen_test');
    store = DownloadStore();
    await store.load();
    source = _FakeSource();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  DownloadService makeService({Future<Uint8List> Function(String url)? onFetch}) {
    return DownloadService(
      store: store,
      root: root,
      sources: [source],
      fetcher: (url, headers) async {
        if (onFetch != null) return onFetch(url);
        return Uint8List.fromList(List.filled(100, 7));
      },
      delay: (_) async {},
    );
  }

  Widget buildApp(DownloadService service) {
    return ChangeNotifierProvider<DownloadService>.value(
      value: service,
      child: MaterialApp(
        theme: AppTheme.pureDark,
        home: const DownloadQueueScreen(),
      ),
    );
  }

  testWidgets('renders empty state when queue has no pending downloads',
      (tester) async {
    final service = makeService();
    await tester.pumpWidget(buildApp(service));
    await tester.pumpAndSettle();

    expect(find.text('Download queue'), findsOneWidget);
    expect(find.byKey(const ValueKey('download_queue_settings_button')), findsNothing);
    expect(find.byTooltip('Download settings'), findsNothing);
    expect(find.text('No downloads in queue'), findsOneWidget);
    expect(
        find.text('Chapters queued for offline reading will appear here.'),
        findsOneWidget);
    service.dispose();
  });

  testWidgets('renders active hero card and reorderable queue items',
      (tester) async {
    final service = makeService();
    service.pause(); // Pause so all 3 stay in queue/active

    await service.enqueue('fsS1', source, _entry, [
      _chapter('ch1', 1),
      _chapter('ch2', 2),
      _chapter('ch3', 3),
    ]);

    await tester.pumpWidget(buildApp(service));
    await tester.pump();

    // Verify queue items exist
    expect(find.text('Solo Leveling'), findsWidgets);
    expect(find.text('Ch. 1'), findsOneWidget);
    expect(find.text('Ch. 2'), findsOneWidget);
    expect(find.text('Ch. 3'), findsOneWidget);

    // Toggle play/pause
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    expect(service.isPaused, isFalse);

    // Pause again
    await tester.tap(find.byIcon(Icons.pause_rounded));
    await tester.pump();
    expect(service.isPaused, isTrue);

    service.dispose();
  });

  testWidgets('cancel button removes chapter from queue', (tester) async {
    final service = makeService();
    service.pause();

    await service.enqueue('fsS1', source, _entry, [
      _chapter('ch1', 1),
      _chapter('ch2', 2),
    ]);

    await tester.pumpWidget(buildApp(service));
    await tester.pump();

    expect(find.text('Ch. 2'), findsOneWidget);

    // Tap cancel button for ch2
    final cancelButtons = find.byIcon(Icons.close_rounded);
    expect(cancelButtons, findsWidgets);
    await tester.tap(cancelButtons.last);
    await tester.pump();

    expect(service.queueItems.any((q) => q.chapterId == 'ch2'), isFalse);
    service.dispose();
  });
}
