import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/chapter_source.dart';

void main() {
  test('SourceEntry carries identity fields', () {
    const e = SourceEntry(
      sourceId: 'source_alpha',
      key: 'abc',
      title: 'T',
      coverUrl: 'u',
    );
    expect(e.sourceId, 'source_alpha');
    expect(e.key, 'abc');
    expect(e.title, 'T');
    expect(e.coverUrl, 'u');
    expect(e.description, isNull);
  });

  test('SourceEntry equality is identity-based on sourceId+key', () {
    const a = SourceEntry(sourceId: 'source_beta', key: 'x', title: 'A', coverUrl: '');
    const b = SourceEntry(sourceId: 'source_beta', key: 'x', title: 'A (retitled)', coverUrl: 'z');
    const c = SourceEntry(sourceId: 'source_alpha', key: 'x', title: 'A', coverUrl: '');
    expect(a, equals(b));
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(equals(c)));
  });
}
