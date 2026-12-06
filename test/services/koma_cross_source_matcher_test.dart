import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/koma_cross_source_matcher.dart';

class _MirrorFakeSource extends ChapterSource {
  _MirrorFakeSource(this.id, this.name, this._hits, this._chapters);

  @override
  final String id;
  @override
  final String name;
  final List<SourceEntry> _hits;
  final List<Chapter> _chapters;
  int searchCalls = 0;

  @override
  String get keyPrefix => id.substring(0, 2);

  @override
  Future<List<SourceEntry>> search(String query,
      {Map<String, dynamic> extraParams = const {}}) async {
    searchCalls++;
    return _hits;
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => _chapters;

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

void main() {
  setUp(() {
    KomaCrossSourceMatcher.instance.clear();
  });

  test('matches normalized titles on other Koma sources and caches the result',
      () async {
    const active = SourceEntry(
      sourceId: 'source_alpha',
      key: 'wc-solo',
      title: 'Solo Leveling!',
      coverUrl: '',
    );
    final wc = _MirrorFakeSource('source_alpha', 'SourceAlpha', [active], []);
    final md = _MirrorFakeSource(
      'source_beta',
      'SourceBeta',
      const [
        SourceEntry(
          sourceId: 'source_beta',
          key: 'md-solo',
          title: 'solo leveling',
          coverUrl: '',
        ),
      ],
      const [
        Chapter(id: 'c1', number: 1, title: 'Ch 1'),
        Chapter(id: 'c2', number: 2, title: 'Ch 2'),
      ],
    );
    final mk = _MirrorFakeSource(
      'source_gamma',
      'SourceGamma',
      const [
        SourceEntry(
          sourceId: 'source_gamma',
          key: 'mk-other',
          title: 'Unrelated Title',
          coverUrl: '',
        ),
      ],
      const [Chapter(id: 'c1', number: 1, title: 'Ch 1')],
    );

    final matches = await KomaCrossSourceMatcher.instance.findMirrors(
      entry: active,
      komaSources: [wc, md, mk],
    );

    expect(wc.searchCalls, 0, reason: 'must skip the already-active source');
    expect(matches, hasLength(1));
    expect(matches.single.source.id, 'source_beta');
    expect(matches.single.chapterCount, 2);
    expect(matches.single.newestChapter, 2);

    final cached = await KomaCrossSourceMatcher.instance.findMirrors(
      entry: active,
      komaSources: [wc, md, mk],
    );
    expect(cached, hasLength(1));
    expect(md.searchCalls, 1, reason: 'a second lookup must hit the cache');
  });

  test('an empty normalized title never queries a source', () async {
    const active = SourceEntry(
      sourceId: 'source_alpha',
      key: 'k',
      title: '!!! ---',
      coverUrl: '',
    );
    final md = _MirrorFakeSource('source_beta', 'SourceBeta', const [], const []);

    expect(
      await KomaCrossSourceMatcher.instance
          .findMirrors(entry: active, komaSources: [md]),
      isEmpty,
    );
    expect(md.searchCalls, 0);
  });

  test('a source that throws is skipped instead of failing the lookup',
      () async {
    const active = SourceEntry(
      sourceId: 'source_alpha',
      key: 'k',
      title: 'Solo Leveling',
      coverUrl: '',
    );
    final broken = _BrokenSource();
    final md = _MirrorFakeSource(
      'source_beta',
      'SourceBeta',
      const [
        SourceEntry(
          sourceId: 'source_beta',
          key: 'md',
          title: 'Solo Leveling',
          coverUrl: '',
        ),
      ],
      const [Chapter(id: 'c1', number: 1)],
    );

    final matches = await KomaCrossSourceMatcher.instance.findMirrors(
      entry: active,
      komaSources: [broken, md],
    );
    expect(matches, hasLength(1));
    expect(matches.single.source.id, 'source_beta');
  });
}

class _BrokenSource extends ChapterSource {
  @override
  String get id => 'source_gamma';
  @override
  String get name => 'SourceGamma';
  @override
  String get keyPrefix => 'mk';

  @override
  Future<List<SourceEntry>> search(String query,
          {Map<String, dynamic> extraParams = const {}}) async =>
      throw Exception('host down');

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}
