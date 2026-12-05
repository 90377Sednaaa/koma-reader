import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/deep_link_service.dart';
import 'package:koma/services/mihon/mihon_repo_url.dart';

void main() {
  group('normalizeRepoUrl', () {
    test('keeps a well-formed repository URL', () {
      expect(
        normalizeRepoUrl('https://raw.githubusercontent.com/a/b/main/index.pb'),
        'https://raw.githubusercontent.com/a/b/main/index.pb',
      );
    });

    test('trims surrounding whitespace', () {
      expect(
        normalizeRepoUrl('  https://example.com/repo/index.json \n'),
        'https://example.com/repo/index.json',
      );
    });

    test('drops trailing slashes so one repository is one row', () {
      expect(
        normalizeRepoUrl('https://example.com/repo/index.pb/'),
        'https://example.com/repo/index.pb',
      );
      expect(
        normalizeRepoUrl('https://example.com/repo///'),
        'https://example.com/repo',
      );
    });

    test('accepts http as well as https', () {
      expect(
        normalizeRepoUrl('http://example.com/index.json'),
        'http://example.com/index.json',
      );
    });

    test('rejects non-web schemes', () {
      // A deep link is untrusted input: these are the payloads that must
      // never reach the repository list.
      expect(normalizeRepoUrl('javascript:alert(1)'), isNull);
      expect(normalizeRepoUrl('intent://scan/#Intent;end'), isNull);
      expect(normalizeRepoUrl('file:///sdcard/index.json'), isNull);
      expect(normalizeRepoUrl('ftp://example.com/index.json'), isNull);
    });

    test('rejects empty, relative, and hostless input', () {
      expect(normalizeRepoUrl(''), isNull);
      expect(normalizeRepoUrl('   '), isNull);
      expect(normalizeRepoUrl('example.com/index.json'), isNull);
      expect(normalizeRepoUrl('https://'), isNull);
    });
  });

  group('looksLikeRepoIndex', () {
    test('accepts the protobuf and json index formats', () {
      // .pb is the primary Mihon v2 format, not an afterthought.
      expect(looksLikeRepoIndex('https://x/repo/index.pb'), isTrue);
      expect(looksLikeRepoIndex('https://x/repo/index.min.json'), isTrue);
      expect(looksLikeRepoIndex('https://x/repo/index.json'), isTrue);
      expect(looksLikeRepoIndex('https://x/repo/INDEX.PB'), isTrue);
    });

    test('rejects a bare directory or an unrelated file', () {
      expect(looksLikeRepoIndex('https://x/repo'), isFalse);
      expect(looksLikeRepoIndex('https://x/repo/index.txt'), isFalse);
    });
  });

  group('decideRepoLink', () {
    test('a new http(s) repository is accepted and normalized', () {
      final decision = decideRepoLink(
        raw: '  https://example.com/repo/index.pb/ ',
        existing: const [],
      );

      expect(decision.action, RepoLinkAction.add);
      expect(decision.url, 'https://example.com/repo/index.pb');
      expect(decision.host, 'example.com');
    });

    test('a malformed link is rejected before any UI is shown', () {
      expect(
        decideRepoLink(raw: 'javascript:alert(1)', existing: const []).action,
        RepoLinkAction.invalid,
      );
    });

    test('an already-configured repository is a duplicate', () {
      final decision = decideRepoLink(
        raw: 'https://example.com/repo/index.pb',
        existing: const ['https://example.com/repo/index.pb'],
      );

      expect(decision.action, RepoLinkAction.duplicate);
    });

    test('a trailing slash on the stored row still counts as a duplicate', () {
      // Rows saved before normalization existed can carry a trailing slash;
      // the deep link must not add a second row for the same repository.
      final decision = decideRepoLink(
        raw: 'https://example.com/repo/index.pb',
        existing: const ['https://example.com/repo/index.pb/'],
      );

      expect(decision.action, RepoLinkAction.duplicate);
    });

    test('a different repository on the same host is not a duplicate', () {
      final decision = decideRepoLink(
        raw: 'https://example.com/other/index.pb',
        existing: const ['https://example.com/repo/index.pb'],
      );

      expect(decision.action, RepoLinkAction.add);
    });
  });
}
