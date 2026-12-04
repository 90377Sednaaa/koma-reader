import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/stub_source.dart';
import 'package:koma/services/stub_source_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('records and reads back a stub source', () async {
    SharedPreferences.setMockInitialValues({});
    final store = StubSourceStore();
    await store.recordAll([
      const StubSource(sourceId: 'mihon_777', name: 'Example Source', lang: 'en'),
    ]);

    final reloaded = StubSourceStore();
    await reloaded.load();
    final stub = reloaded.forSourceId('mihon_777');
    expect(stub, isNotNull);
    expect(stub!.name, 'Example Source');
    expect(stub.lang, 'en');
    expect(stub.label, 'Example Source');
  });

  test('a blank name never erases a stored one', () async {
    SharedPreferences.setMockInitialValues({});
    final store = StubSourceStore();
    await store.recordAll([
      const StubSource(sourceId: 'mihon_777', name: 'Example Source'),
    ]);
    await store.recordAll([const StubSource(sourceId: 'mihon_777')]);

    expect(store.forSourceId('mihon_777')!.name, 'Example Source');
  });

  test('an unnamed stub falls back to its id as the label', () async {
    SharedPreferences.setMockInitialValues({});
    final store = StubSourceStore();
    await store.recordAll([const StubSource(sourceId: 'mihon_42')]);

    expect(store.forSourceId('mihon_42')!.label, 'mihon_42');
  });

  test('a corrupt payload degrades to empty instead of throwing', () async {
    SharedPreferences.setMockInitialValues({
      StubSourceStore.storageKey: 'not json at all',
    });
    final store = StubSourceStore();
    await store.load();

    expect(store.all, isEmpty);
    // And the next write still works.
    await store.recordAll([const StubSource(sourceId: 'mihon_1', name: 'X')]);
    expect(store.forSourceId('mihon_1')!.name, 'X');
  });

  test('remove and clear persist', () async {
    SharedPreferences.setMockInitialValues({});
    final store = StubSourceStore();
    await store.recordAll([
      const StubSource(sourceId: 'a', name: 'A'),
      const StubSource(sourceId: 'b', name: 'B'),
    ]);

    await store.remove('a');
    expect(store.forSourceId('a'), isNull);
    expect(store.forSourceId('b'), isNotNull);

    await store.clear();
    final reloaded = StubSourceStore();
    await reloaded.load();
    expect(reloaded.all, isEmpty);
  });

  test('reads a map written by an older shape', () async {
    SharedPreferences.setMockInitialValues({
      StubSourceStore.storageKey: jsonEncode({
        'mihon_9': {'name': 'Old', 'lang': 'ja'},
      }),
    });
    final store = StubSourceStore();
    await store.load();

    expect(store.forSourceId('mihon_9')!.name, 'Old');
    expect(store.forSourceId('mihon_9')!.lang, 'ja');
  });
}
