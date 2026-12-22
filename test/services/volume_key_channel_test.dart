import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/volume_key_channel.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _StubSource extends ChapterSource {
  @override
  String get id => 'stub';
  @override
  String get name => 'Stub';
  @override
  String get keyPrefix => 'st';
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(id: 'c1', number: 1, title: 'Ch 1'),
        Chapter(id: 'c2', number: 2, title: 'Ch 2'),
      ];
  @override
  Future<List<String>> pages(Chapter chapter) async => [
        'https://example.com/${chapter.id}_1.jpg',
        'https://example.com/${chapter.id}_2.jpg',
      ];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('VolumeKeyChannel forwards native onVolumeKey events and toggles intercept',
      () async {
    final calls = <MethodCall>[];
    const channel = MethodChannel('koma/volume_keys_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final bridge = VolumeKeyChannel(channel: channel);
    final events = <VolumeKeyDirection>[];
    final sub = bridge.events.listen(events.add);
    addTearDown(sub.cancel);

    await bridge.setInterceptEnabled(true);
    await bridge.setInterceptEnabled(false);

    expect(calls, hasLength(2));
    expect(calls[0].method, 'setInterceptEnabled');
    expect((calls[0].arguments as Map)['enabled'], isTrue);
    expect((calls[1].arguments as Map)['enabled'], isFalse);

    final codec = const StandardMethodCodec();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      'koma/volume_keys_test',
      codec.encodeMethodCall(const MethodCall('onVolumeKey', 'down')),
      (_) {},
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      'koma/volume_keys_test',
      codec.encodeMethodCall(const MethodCall('onVolumeKey', 'up')),
      (_) {},
    );

    expect(events, [VolumeKeyDirection.down, VolumeKeyDirection.up]);
  });

  testWidgets('ReaderScreen enables native volume intercept and advances pages on native volume key',
      (tester) async {
    final interceptCalls = <bool>[];
    const channel = MethodChannel(VolumeKeyChannel.channelName);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setInterceptEnabled') {
        interceptCalls.add((call.arguments as Map)['enabled'] as bool);
      }
      return true;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    SharedPreferences.setMockInitialValues({
      'reader_mode': 'ltr',
      'reader_volume_paging': true,
    });
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ],
        child: MaterialApp(
          home: ReaderScreen(
            entry: const SourceEntry(
              sourceId: 'stub',
              key: 'k1',
              title: 'Volume Test',
              coverUrl: '',
            ),
            source: _StubSource(),
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(interceptCalls, contains(true));
    expect(state.debugPageIndex, 0);

    final codec = const StandardMethodCodec();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
      VolumeKeyChannel.channelName,
      codec.encodeMethodCall(const MethodCall('onVolumeKey', 'down')),
      (_) {},
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(state.debugPageIndex, 1);

    // Disposing ReaderScreen disables native interception.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(interceptCalls.last, isFalse);
  });
}
