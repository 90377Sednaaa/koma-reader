import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';

void main() {
  group('Mihon NSFW & Search Matching Logic', () {
    final sfwExt = const MihonExtension(
      pkg: 'eu.kanade.tachiyomi.extension.en.comicfury',
      name: 'Comic Fury',
      versionName: '1.6.1',
      versionCode: 1,
      isNsfw: false,
      nsfw: 0,
      lang: 'en',
    );

    final nsfwExt = const MihonExtension(
      pkg: 'eu.kanade.tachiyomi.extension.all.asmhentai',
      name: 'AsmHentai',
      versionName: '1.6.13',
      versionCode: 13,
      isNsfw: true,
      nsfw: 1,
      lang: 'all',
    );

    final mixedExt = const MihonExtension(
      pkg: 'eu.kanade.tachiyomi.extension.en.comix',
      name: 'Comix',
      versionName: '1.6.58',
      versionCode: 58,
      isNsfw: true,
      nsfw: 2,
      lang: 'en',
    );

    bool isExtVisible(MihonExtension ext, {required bool showNsfw, required String query}) {
      if (!showNsfw && ext.isNsfw && query.isEmpty) return false;
      if (query.isNotEmpty && !ext.name.toLowerCase().contains(query)) return false;
      return true;
    }

    test('nsfw == 2 is marked as mixed', () {
      expect(mixedExt.isMixed, isTrue);
      expect(nsfwExt.isMixed, isFalse);
      expect(sfwExt.isMixed, isFalse);
    });

    test('browse filtering hides NSFW when showNsfw is false and query is empty', () {
      final list = [sfwExt, nsfwExt, mixedExt];
      final filtered = list.where((ext) => isExtVisible(ext, showNsfw: false, query: '')).toList();

      expect(filtered.length, equals(1));
      expect(filtered.first.name, equals('Comic Fury'));
    });

    test('browse filtering includes NSFW when showNsfw is true', () {
      final list = [sfwExt, nsfwExt, mixedExt];
      final filtered = list.where((ext) => isExtVisible(ext, showNsfw: true, query: '')).toList();

      expect(filtered.length, equals(3));
    });

    test('explicit search query matches NSFW extensions even if showNsfw is false', () {
      final list = [sfwExt, nsfwExt, mixedExt];
      final query = 'asmhentai'.toLowerCase().trim();
      final filtered = list.where((ext) => isExtVisible(ext, showNsfw: false, query: query)).toList();

      expect(filtered.length, equals(1));
      expect(filtered.first.name, equals('AsmHentai'));
    });
  });
}
