import 'package:flutter_test/flutter_test.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CatalogProvider Extension Integration', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('registers extension sources and separates them from komaSources', () async {
      final provider = CatalogProvider();
      expect(provider.komaSources.length, 1);
      expect(provider.extensionSources.isEmpty, true);

      final adapter = MihonSourceAdapter(
        sourceId: '123456',
        sourceName: 'Flame Comics',
        baseUrl: 'https://flamecomics.xyz',
      );

      await provider.registerExtensionSources([adapter]);
      expect(provider.sources.length, 2);
      expect(provider.komaSources.length, 1);
      expect(provider.extensionSources.length, 1);
      expect(provider.extensionSources.first.name, 'Flame Comics');
      expect(provider.sourceFor('mihon_123456'), adapter);
    });

    test('allows setting extension as primarySource', () async {
      final provider = CatalogProvider();
      final adapter = MihonSourceAdapter(
        sourceId: '123456',
        sourceName: 'Flame Comics',
        baseUrl: 'https://flamecomics.xyz',
      );

      await provider.registerExtensionSources([adapter]);
      await provider.setPrimarySource('mihon_123456');

      expect(provider.primarySourceId, 'mihon_123456');
      expect(provider.primarySource, adapter);
      expect(provider.orderedSources.first, adapter);
    });

    test('CatalogProvider retains extension as primarySource when re-registered', () async {
      SharedPreferences.setMockInitialValues({
        CatalogProvider.primarySourcePreferenceKey: 'mihon_ext_1',
      });
      final catalog = CatalogProvider();
      expect(catalog.primarySourceId, equals('local'));

      final adapter = MihonSourceAdapter(
        sourceId: 'ext_1',
        sourceName: 'Asura Scans',
        baseUrl: 'https://asuracomic.net',
      );
      await catalog.registerExtensionSources([adapter]);

      expect(catalog.primarySourceId, equals('mihon_ext_1'));
      expect(catalog.primarySource.id, equals('mihon_ext_1'));
    });

    test('setPrimarySource invalidates orderedSources cache', () async {
      final provider = CatalogProvider();
      final adapter = MihonSourceAdapter(
        sourceId: '123456',
        sourceName: 'Flame Comics',
        baseUrl: 'https://flamecomics.xyz',
      );
      await provider.registerExtensionSources([adapter]);
      expect(provider.orderedSources.first.id, 'local');

      await provider.setPrimarySource('mihon_123456');
      expect(provider.orderedSources.first.id, 'mihon_123456');

      await provider.setPrimarySource('local');
      expect(provider.orderedSources.first.id, 'local');
    });

    test('sourceFor dynamically backfills MihonSourceAdapter from installed extensions if not yet registered', () {
      final ext = MihonExtension(
        pkg: 'eu.kanade.tachiyomi.extension.all.mangafire',
        name: 'MangaFire',
        versionName: '1.4.0',
        versionCode: 140,
        sources: const [
          MihonSourceInfo(id: '6084907896154116083', name: 'MangaFire (EN)', lang: 'en'),
        ],
      );
      final cache = <String, List<MihonSourceInfo>>{};
      mergeInstalledExtensions([
        {
          'pkg': ext.pkg,
          'name': ext.name,
          'version': ext.versionName,
          'versionCode': ext.versionCode,
          'sources': [
            {'id': '6084907896154116083', 'name': 'MangaFire (EN)', 'lang': 'en'}
          ],
        }
      ], cache);

      final service = MihonExtensionService();
      MihonExtensionService.setInstanceForTesting(service);
      // Simulate installed extensions in service
      final merged = mergeInstalledExtensions([
        {
          'pkg': ext.pkg,
          'name': ext.name,
          'version': ext.versionName,
          'versionCode': ext.versionCode,
          'sources': [
            {'id': '6084907896154116083', 'name': 'MangaFire (EN)', 'lang': 'en'}
          ],
        }
      ], {});

      final provider = CatalogProvider();
      expect(provider.sources.any((s) => s.id == 'mihon_6084907896154116083'), isFalse);

      final resolved = provider.sourceFor('mihon_6084907896154116083', installedList: merged.extensions);
      expect(resolved, isNotNull);
      expect(resolved!.name, 'MangaFire (EN)');
      expect(provider.sources.contains(resolved), isTrue);
    });
  });
}
