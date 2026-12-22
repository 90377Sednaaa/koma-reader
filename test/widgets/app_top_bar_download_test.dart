import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/screens/profile/download_queue_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/widgets/app_top_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSource extends ChapterSource {
  @override
  String get id => 'test';
  @override
  String get name => 'Test';
  @override
  String get keyPrefix => 'ts';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];
  @override
  Future<List<SourceEntry>> search(String q, {Map<String, dynamic> extraParams = const {}}) async => const [];
  @override
  Future<SourceFeedPage> discover({int page = 1, SourceFeed feed = SourceFeed.latest, Map<String, dynamic> extraParams = const {}}) async => const SourceFeedPage.empty();
  @override
  Future<List<Chapter>> chapters(SourceEntry e) async => const [];
  @override
  Future<List<String>> pages(Chapter c) async => const ['https://example.com/1.jpg'];
}

void main() {
  testWidgets('AppTopBar renders download indicator when downloads are active', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = DownloadStore();
    final tempDir = Directory.systemTemp.createTempSync('koma_bar_test_');
    addTearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final service = DownloadService(store: store, root: tempDir);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: const MaterialApp(
          home: Scaffold(
            appBar: PreferredSize(
              preferredSize: Size.fromHeight(56),
              child: AppTopBar(title: 'Koma'),
            ),
          ),
        ),
      ),
    );

    // Initially no active downloads
    expect(find.byIcon(Icons.downloading_rounded), findsNothing);

    // Enqueue a download
    unawaited(service.enqueue(
      'ts:m1',
      _FakeSource(),
      const SourceEntry(sourceId: 'test', key: 'm1', title: 'M1', coverUrl: ''),
      [const Chapter(id: 'c1', number: 1, title: 'Ch 1')],
    ));

    await tester.pump();
    expect(find.byIcon(Icons.downloading_rounded), findsOneWidget);
    // Download queue action renders borderless (no circular GlassIconButton).
    expect(
      find.ancestor(
        of: find.byIcon(Icons.downloading_rounded),
        matching: find.byType(GlassIconButton),
      ),
      findsNothing,
    );

    // Tapping navigates directly to DownloadQueueScreen.
    await tester.tap(find.byIcon(Icons.downloading_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.byType(DownloadQueueScreen), findsOneWidget);
  });

  testWidgets('AppTopBar can suppress the queue button for Title Details',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = DownloadStore();
    final tempDir = Directory.systemTemp.createTempSync('koma_bar_optout_');
    addTearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final service = DownloadService(store: store, root: tempDir);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<DownloadService>.value(value: service),
        ],
        child: const MaterialApp(
          home: Scaffold(
            appBar: PreferredSize(
              preferredSize: Size.fromHeight(56),
              child: AppTopBar(
                title: 'Title Details',
                showDownloads: false,
              ),
            ),
          ),
        ),
      ),
    );

    unawaited(service.enqueue(
      'ts:m1',
      _FakeSource(),
      const SourceEntry(sourceId: 'test', key: 'm1', title: 'M1', coverUrl: ''),
      [const Chapter(id: 'c1', number: 1, title: 'Ch 1')],
    ));

    await tester.pump();
    expect(find.byIcon(Icons.downloading_rounded), findsNothing);
  });
}
