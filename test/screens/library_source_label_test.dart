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
}
