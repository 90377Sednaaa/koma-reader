import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/library/library_screen.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('resolveSourceLabel', () {
    test('resolves built-in Koma sources accurately', () {
      expect(resolveSourceLabel('local'), 'Local source');
    });

    test('resolves community extension sourceId via installed extension sources', () {
      const ext = MihonExtension(
        pkg: 'eu.kanade.tachiyomi.extension.all.mangafire',
        name: 'MangaFire',
        versionName: '1.4.0',
        versionCode: 140,
        sources: [
          MihonSourceInfo(id: '6084907896154116083', name: 'MangaFire (EN)', lang: 'en'),
        ],
      );

      expect(
        resolveSourceLabel(
          'mihon_6084907896154116083',
          installedList: const [ext],
        ),
        'MangaFire (EN)',
      );
    });

    test('falls back gracefully to clean name when source is not indexed', () {
      expect(resolveSourceLabel(''), isNull);
      expect(resolveSourceLabel('unknown_custom_source'), 'unknown_custom_source');
    });
  });

  group('isMissingSource', () {
    test('flags an uninstalled community source', () {
      expect(isMissingSource('mihon_8123456', const []), isTrue);
      expect(
        isMissingSource('mihon_8123456', const ['mihon_1', 'mihon_2']),
        isTrue,
      );
    });

    test('never flags a source this device can run', () {
      expect(
        isMissingSource('mihon_8123456', const ['mihon_8123456']),
        isFalse,
      );
    });

    test('never flags local or a source-less legacy row', () {
      expect(isMissingSource('local', const []), isFalse);
      expect(isMissingSource('', const []), isFalse);
      // A legacy payload row keyed by a non-mihon id has no extension to miss.
      expect(isMissingSource('unknown_custom_source', const []), isFalse);
    });
  });
}
