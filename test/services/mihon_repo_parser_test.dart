import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_repo_parser.dart';

const String _fixturePath = 'test/fixtures/mihon_index_sample.pb';

MihonExtension _byName(List<MihonExtension> list, String name) =>
    list.firstWhere((e) => e.name == name);

void main() {
  group('MihonRepoParser', () {
    test('parses empty or invalid bytes gracefully without throwing', () {
      expect(MihonRepoParser.parse([]), isEmpty);
      expect(MihonRepoParser.parse([1, 2, 3]), isEmpty);
    });

    test('parses legacy JSON repository arrays', () {
      final jsonSample = jsonEncode([
        {
          'name': 'Sample Scans',
          'pkg': 'eu.kanade.tachiyomi.extension.en.sample',
          'apk': 'sample-v1.0.0.apk',
          'lang': 'en',
          'code': 100,
          'version': '1.0.0',
          'nsfw': 0,
          'sources': [
            {
              'name': 'Sample Scans',
              'lang': 'en',
              'id': 'sample_1',
              'baseUrl': 'https://sample.org',
            }
          ]
        }
      ]);

      final parsed = MihonRepoParser.parse(utf8.encode(jsonSample));
      expect(parsed, hasLength(1));
      expect(parsed.first.name, 'Sample Scans');
      expect(parsed.first.pkg, 'eu.kanade.tachiyomi.extension.en.sample');
      expect(parsed.first.versionName, '1.0.0');
      expect(parsed.first.versionCode, 100);
      expect(parsed.first.isNsfw, isFalse);
      expect(parsed.first.sources, hasLength(1));
      expect(parsed.first.sources.first.id, 'sample_1');
    });

    test('parses the committed index.pb fixture from disk', () {
      final file = File(_fixturePath);
      expect(file.existsSync(), isTrue,
          reason: 'the trimmed protobuf fixture must be committed');

      final rawBytes = file.readAsBytesSync();
      final parsed = MihonRepoParser.parse(rawBytes);

      // The fixture carries four records in the first field-101 wrapper and one
      // in a second wrapper (multiple top-level field-101 messages).
      expect(parsed, hasLength(5));

      // Every record declares the 1.6 source-api (field 4 -> extensionLib).
      expect(parsed.every((e) => e.extensionLib == '1.6'), isTrue);
      expect(parsed.every((e) => e.isApi16), isTrue);

      // At least one record exposes more than one source.
      expect(parsed.where((e) => e.sources.length >= 2).isNotEmpty, isTrue);
    });

    test('preserves the NSFW / mixed / safe (field 7) enum values', () {
      final parsed = MihonRepoParser.parse(File(_fixturePath).readAsBytesSync());

      final nsfw = _byName(parsed, 'Nsfw Sample Scans');
      expect(nsfw.pkg, 'eu.kanade.tachiyomi.extension.en.nsfwsample');
      expect(nsfw.lang, 'en');
      expect(nsfw.nsfw, 3);
      expect(nsfw.isNsfw, isTrue);

      final mixed = _byName(parsed, 'Mixed Sample Ja');
      expect(mixed.nsfw, 2);
      expect(mixed.isNsfw, isFalse);
      expect(mixed.isMixed, isTrue);

      final safe = _byName(parsed, 'Multi Sample');
      expect(safe.nsfw, 1);
      expect(safe.isNsfw, isFalse);
    });

    test('parses asset field 501 as the companion URL and keeps apk/icon clean', () {
      final parsed = MihonRepoParser.parse(File(_fixturePath).readAsBytesSync());
      final nsfw = _byName(parsed, 'Nsfw Sample Scans');

      expect(nsfw.apk, startsWith('https://github.com/sampleorg/extensions/releases/download/'));
      expect(nsfw.iconUrl, contains('jsdelivr.net'));
      expect(nsfw.companionUrl, isNotNull);
      expect(nsfw.companionUrl, startsWith('https://github.com/sampleorg/extensions/releases/download/'));
      // A clean URL has no embedded null bytes from skipped wire fields.
      expect(nsfw.apk!.contains('\x00'), isFalse);
      expect(nsfw.companionUrl!.contains('\x00'), isFalse);
    });

    test('exposes the top-level field 3 signing fingerprint', () {
      final index = MihonRepoParser.parseIndex(File(_fixturePath).readAsBytesSync());
      expect(index.signingFingerprint, isNotNull);
      expect(index.signingFingerprint, startsWith('9add655a'));
    });

    test('does not truncate a record that opens with fixed32/64 fields', () {
      // "Wire Skip Scans" begins with f30 (fixed32) and f31 (fixed64) before
      // its identity fields. A parser that breaks on unknown wire types would
      // drop this record; a correct one skips the payload and keeps going.
      final parsed = MihonRepoParser.parse(File(_fixturePath).readAsBytesSync());
      final wire = _byName(parsed, 'Wire Skip Scans');
      expect(wire.pkg, 'eu.kanade.tachiyomi.extension.en.wireskip');
      expect(wire.nsfw, 1);
      expect(wire.sources, hasLength(1));
      expect(wire.extensionLib, '1.6');
    });

    test('parses every top-level field-101 wrapper (not just the first)', () {
      final parsed = MihonRepoParser.parse(File(_fixturePath).readAsBytesSync());
      final second = parsed.where((e) => e.name == 'Second Wrapper');
      expect(second, hasLength(1));
      expect(second.single.pkg, 'eu.kanade.tachiyomi.extension.en.secondwrapper');
    });

    test('parses Mihon v2 JSON object index with extensionList and contentWarning', () {
      final v2Json = jsonEncode({
        'name': 'Custom Community Repo',
        'signingKey': 'deadbeef12345678',
        'extensionList': {
          'extensions': [
            {
              'name': 'AchyManga',
              'packageName': 'eu.kanade.tachiyomi.extension.all.achymanga',
              'resources': {
                'apkUrl': 'tachiyomi-all.achymanga-v1.6.1.apk',
                'iconUrl': 'https://cdn.example/icon.png',
                'jarUrl': 'https://cdn.example/achy.jar',
              },
              'extensionLib': '1.6',
              'versionCode': '106001',
              'versionName': '1.6.1',
              'contentWarning': 'CONTENT_WARNING_MIXED',
              'sources': [
                {
                  'id': '9124545289113350724',
                  'name': 'AchyManga',
                  'language': 'es',
                  'homeUrl': 'https://achymanga.online',
                },
              ],
            },
          ],
        },
      });

      final index = MihonRepoParser.parseIndex(
        utf8.encode(v2Json),
        repoUrl: 'https://example.org/repo/index.json',
      );
      expect(index.repoName, 'Custom Community Repo');
      expect(index.signingFingerprint, 'deadbeef12345678');
      expect(index.extensions, hasLength(1));

      final ext = index.extensions.single;
      expect(ext.pkg, 'eu.kanade.tachiyomi.extension.all.achymanga');
      expect(ext.versionCode, 106001);
      expect(ext.versionName, '1.6.1');
      expect(ext.extensionLib, '1.6');
      expect(ext.isMixed, isTrue);
      expect(ext.isNsfw, isFalse);
      expect(ext.repoLabel, 'Custom Community Repo');
      expect(
        ext.apk,
        'https://example.org/repo/apk/tachiyomi-all.achymanga-v1.6.1.apk',
      );
      expect(ext.sources.single.lang, 'es');
      expect(ext.sources.single.baseUrl, 'https://achymanga.online');
    });

    test('strips legacy "Tachiyomi: " prefix from extension names', () {
      expect(stripExtensionNamePrefix('Tachiyomi: MangaFire'), 'MangaFire');
      expect(stripExtensionNamePrefix('tachiyomi:Asura Scans'), 'Asura Scans');
      expect(stripExtensionNamePrefix('Flame Comics'), 'Flame Comics');

      final parsed = MihonRepoParser.parse(
        utf8.encode(
          jsonEncode([
            {
              'name': 'Tachiyomi: Sample Scans',
              'pkg': 'eu.kanade.tachiyomi.extension.en.samplescans',
              'code': 1,
              'version': '1.0',
            },
          ]),
        ),
      );
      expect(parsed.single.name, 'Sample Scans');
      expect(parsed.single.displayName, 'Sample Scans');
    });
  });
}
