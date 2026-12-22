import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:koma/screens/detail/synopsis_markdown.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseSynopsisMarkdown', () {
    test('parses community extension synopsis with bold, links, and escapes',
        () {
      const raw = r'''
\---
\- **Won the Excellence Award for Manga at the Japan Media Arts Festival in 2006**

\---
Official Release:
\- Indonesian release by Elex Media (2007)

**Alternative Names:**
- Yotsuba to!

**Links:**
- [MyAnimeList](https://myanimelist.net/manga/104/)
- [AniList](https://anilist.co/manga/30104/)
''';

      final segments = parseSynopsisMarkdown(raw);

      // Dividers rendered cleanly without raw backslash-dashes.
      expect(segments.where((s) => s.isDivider).length, 2);
      expect(segments.any((s) => s.text.contains(r'\---')), isFalse);
      expect(segments.any((s) => s.text.contains(r'\-')), isFalse);

      // Bold headings and award text parsed as bold without raw `**`.
      final boldTexts =
          segments.where((s) => s.bold).map((s) => s.text).toList();
      expect(
        boldTexts,
        containsAll([
          'Won the Excellence Award for Manga at the Japan Media Arts Festival in 2006',
          'Alternative Names:',
          'Links:',
        ]),
      );
      expect(segments.any((s) => s.text.contains('**')), isFalse);

      // Markdown links parsed with clean label and target URL.
      final links = segments.where((s) => s.isLink).toList();
      expect(links.length, 2);
      expect(links[0].text, 'MyAnimeList');
      expect(links[0].url, 'https://myanimelist.net/manga/104/');
      expect(links[1].text, 'AniList');
      expect(links[1].url, 'https://anilist.co/manga/30104/');

      // Bullets normalized to typographic bullets.
      final fullText = segments.map((s) => s.text).join();
      expect(fullText, contains('• Indonesian release by Elex Media (2007)'));
      expect(fullText, contains('• Yotsuba to!'));
      expect(fullText, contains('• MyAnimeList'));
    });

    test('parses bare URLs without swallowing trailing punctuation', () {
      final segments = parseSynopsisMarkdown(
        'Read more at https://example.com/manga/123.',
      );
      final links = segments.where((s) => s.isLink).toList();
      expect(links.length, 1);
      expect(links.first.text, 'https://example.com/manga/123');
      expect(links.first.url, 'https://example.com/manga/123');
      expect(segments.last.text, '.');
    });

    test('preserves underscores inside snake_case words', () {
      final segments = parseSynopsisMarkdown('hello_world_test and _italic_');
      expect(
        segments.any((s) => s.text == 'hello_world_test and ' && !s.italic),
        isTrue,
      );
      expect(
        segments.any((s) => s.text == 'italic' && s.italic),
        isTrue,
      );
    });

    test('buildSynopsisTextSpan wires recognizers only on links', () {
      final segments = parseSynopsisMarkdown(
        '**Links:** [AniList](https://anilist.co/manga/30104/)',
      );
      final created = <TapGestureRecognizer>[];
      addTearDown(() {
        for (final r in created) {
          r.dispose();
        }
      });

      final span = buildSynopsisTextSpan(
        segments: segments,
        baseStyle: const TextStyle(color: Colors.grey),
        boldColor: Colors.white,
        linkColor: Colors.blue,
        recognizerForIndex: (_, _) {
          final r = TapGestureRecognizer();
          created.add(r);
          return r;
        },
      );

      final children = span.children!.cast<TextSpan>();
      final boldChild = children.firstWhere((c) => c.text == 'Links:');
      expect(boldChild.style?.fontWeight, FontWeight.w700);
      expect(boldChild.style?.color, Colors.white);
      expect(boldChild.recognizer, isNull);

      final linkChild = children.firstWhere((c) => c.text == 'AniList');
      expect(linkChild.style?.color, Colors.blue);
      expect(linkChild.style?.decoration, TextDecoration.underline);
      expect(linkChild.recognizer, isNotNull);
      expect(created.length, 1);
    });
  });
}
