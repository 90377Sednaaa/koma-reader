import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';

void main() {
  group('MihonSourceAdapter.seriesUrl', () {
    test('passes through absolute http and https URLs untouched', () {
      final adapter = MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'Asura Scans',
        baseUrl: 'https://asuracomic.net',
      );

      final entryHttps = const SourceEntry(
        sourceId: '12345',
        key: 'https://asuracomic.net/series/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(entryHttps),
        equals('https://asuracomic.net/series/solo-leveling'),
      );

      final entryHttp = const SourceEntry(
        sourceId: '12345',
        key: 'http://custom-mirror.net/series/100',
        title: 'Custom Title',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(entryHttp),
        equals('http://custom-mirror.net/series/100'),
      );
    });

    test('joins relative keys with baseUrl cleanly', () {
      final adapter = MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'SourceGamma',
        baseUrl: 'https://source_gamma.com/',
      );

      final entryWithSlash = const SourceEntry(
        sourceId: '12345',
        key: '/manga/one-piece',
        title: 'One Piece',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(entryWithSlash),
        equals('https://source_gamma.com/manga/one-piece'),
      );

      final entryWithoutSlash = const SourceEntry(
        sourceId: '12345',
        key: 'manga/one-piece',
        title: 'One Piece',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(entryWithoutSlash),
        equals('https://source_gamma.com/manga/one-piece'),
      );
    });

    test('returns null for relative keys when baseUrl is empty', () {
      final adapter = MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'Unknown Source',
        baseUrl: '',
      );

      final relativeEntry = const SourceEntry(
        sourceId: '12345',
        key: '/manga/one-piece',
        title: 'One Piece',
        coverUrl: '',
      );
      expect(adapter.seriesUrl(relativeEntry), isNull);
    });

    test('still resolves absolute URL even if baseUrl is empty', () {
      final adapter = MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'Unknown Source',
        baseUrl: '',
      );

      final absoluteEntry = const SourceEntry(
        sourceId: '12345',
        key: 'https://external-site.com/title/123',
        title: 'External',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(absoluteEntry),
        equals('https://external-site.com/title/123'),
      );
    });
  });
}
