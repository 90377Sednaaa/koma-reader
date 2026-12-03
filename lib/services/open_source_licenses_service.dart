import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

/// Metadata and full license text for an open-source library or technology
/// acknowledged by Koma.
class LibraryLicenseInfo {
  const LibraryLicenseInfo({
    required this.name,
    this.version,
    this.author,
    required this.licenseName,
    required this.licenseText,
  });

  final String name;
  final String? version;
  final String? author;
  final String licenseName;
  final String licenseText;
}

/// Aggregates Flutter/Dart package licenses from [LicenseRegistry] together
/// with native Android libraries, extension host dependencies, and bundled
/// font attributions.
class OpenSourceLicensesService {
  OpenSourceLicensesService._();

  static const Map<String, ({String? version, String? author})>
      _knownPubMetadata = {
    'flutter': (version: null, author: 'Google LLC'),
    'cached_network_image': (version: '4.0.7', author: 'Baseflow'),
    'connectivity_plus': (version: '7.3.2', author: 'Flutter Community'),
    'dio': (version: '5.11.1', author: 'cfug.dev'),
    'file': (version: '7.0.1', author: 'Dart Team'),
    'file_picker': (version: '13.4.0', author: 'Miguel Ruivo'),
    'flutter_cache_manager': (version: '3.5.0', author: 'Baseflow'),
    'flutter_foreground_task': (version: '11.0.3', author: 'Dev-hwang'),
    'flutter_secure_storage': (version: '11.2.0', author: 'German Saprykin'),
    'flutter_svg': (version: '2.4.0', author: 'Flutter Team'),
    'gal': (version: '3.0.1', author: 'Kaito'),
    'http': (version: '1.6.0', author: 'Dart Team'),
    'image': (version: '4.13.1', author: 'Brendan Duncan'),
    'intl': (version: '0.20.3', author: 'Dart Team'),
    'material_new_shapes': (version: '1.0.0', author: 'Flutter Team'),
    'package_info_plus': (version: '10.2.2', author: 'Flutter Community'),
    'path_provider': (version: '2.1.5', author: 'Flutter Team'),
    'provider': (version: '6.1.5+1', author: 'Remi Rousselet'),
    'share_plus': (version: '13.3.1', author: 'Flutter Community'),
    'shared_preferences': (version: '2.5.6', author: 'Flutter Team'),
    'url_launcher': (version: '6.3.3', author: 'Flutter Team'),
    'wakelock_plus': (version: '1.8.2', author: 'Flutter Community'),
    'webview_flutter': (version: '4.14.1', author: 'Flutter Team'),
  };

  static const String _apache2Summary =
      'Licensed under the Apache License, Version 2.0 (the "License");\n'
      'you may not use this file except in compliance with the License.\n'
      'You may obtain a copy of the License at\n\n'
      '    https://www.apache.org/licenses/LICENSE-2.0\n\n'
      'Unless required by applicable law or agreed to in writing, software\n'
      'distributed under the License is distributed on an "AS IS" BASIS,\n'
      'WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.\n'
      'See the License for the specific language governing permissions and\n'
      'limitations under the License.';

  static String _mitLicenseText(String copyright) =>
      '$copyright\n\n'
      'Permission is hereby granted, free of charge, to any person obtaining a copy\n'
      'of this software and associated documentation files (the "Software"), to deal\n'
      'in the Software without restriction, including without limitation the rights\n'
      'to use, copy, modify, merge, publish, distribute, sublicense, and/or sell\n'
      'copies of the Software, and to permit persons to whom the Software is\n'
      'furnished to do so, subject to the following conditions:\n\n'
      'The above copyright notice and this permission notice shall be included in all\n'
      'copies or substantial portions of the Software.\n\n'
      'THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR\n'
      'IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,\n'
      'FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE\n'
      'AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER\n'
      'LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,\n'
      'OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE\n'
      'SOFTWARE.';

  /// Infers a concise, user-friendly license badge label from full [text].
  static String detectLicenseName(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('apache license') && lower.contains('2.0')) {
      return 'Apache License 2.0';
    }
    if (lower.contains('sil open font license')) {
      return 'SIL Open Font License 1.1';
    }
    if (lower.contains('mozilla public license') && lower.contains('2.0')) {
      return 'MPL 2.0';
    }
    if (lower.contains('gnu lesser general public license')) {
      return 'LGPL License';
    }
    if (lower.contains('gnu general public license')) {
      return 'GPL License';
    }
    if (lower.contains('mit license') ||
        lower.contains('permission is hereby granted, free of charge')) {
      return 'MIT License';
    }
    if (lower.contains('isc license') ||
        lower.contains(
          'permission to use, copy, modify, and/or distribute this software',
        )) {
      return 'ISC License';
    }
    if (lower.contains('redistribution and use in source and binary forms')) {
      if (lower.contains('neither the name of') ||
          lower.contains('3. neither the name')) {
        return 'BSD 3-Clause License';
      }
      return 'BSD 2-Clause License';
    }
    if (lower.contains('altered source versions must be plainly marked')) {
      return 'Zlib License';
    }
    return 'Open Source License';
  }

  /// Native Android, extension-host, and bundled asset attributions not
  /// automatically registered through Dart's [LicenseRegistry].
  static List<LibraryLicenseInfo> nativeAcknowledgements({
    String? poppinsOflText,
  }) {
    final ofl = (poppinsOflText?.trim().isNotEmpty ?? false)
        ? poppinsOflText!.trim()
        : 'Copyright 2020 The Poppins Project Authors '
            '(https://github.com/itfoundry/Poppins)\n\n'
            'This Font Software is licensed under the SIL Open Font License, '
            'Version 1.1 (https://scripts.sil.org/OFL).';

    return [
      const LibraryLicenseInfo(
        name: 'AndroidX Preference KTX',
        version: '1.2.1',
        author: 'The Android Open Source Project',
        licenseName: 'Apache License 2.0',
        licenseText: _apache2Summary,
      ),
      const LibraryLicenseInfo(
        name: 'AndroidX WebKit',
        version: '1.15.0',
        author: 'The Android Open Source Project',
        licenseName: 'Apache License 2.0',
        licenseText: _apache2Summary,
      ),
      LibraryLicenseInfo(
        name: 'Injekt',
        version: '1.16.1',
        author: 'Uygar Kohesive',
        licenseName: 'MIT License',
        licenseText: _mitLicenseText('Copyright (c) Uygar Kohesive'),
      ),
      LibraryLicenseInfo(
        name: 'Jsoup',
        version: '1.23.1',
        author: 'Jonathan Hedley',
        licenseName: 'MIT License',
        licenseText: _mitLicenseText('Copyright (c) Jonathan Hedley'),
      ),
      const LibraryLicenseInfo(
        name: 'Kotlin Coroutines Android',
        version: '1.11.0',
        author: 'JetBrains',
        licenseName: 'Apache License 2.0',
        licenseText: _apache2Summary,
      ),
      const LibraryLicenseInfo(
        name: 'Kotlinx Serialization',
        version: '1.11.0',
        author: 'JetBrains',
        licenseName: 'Apache License 2.0',
        licenseText: _apache2Summary,
      ),
      const LibraryLicenseInfo(
        name: 'Mihon / Tachiyomi Source API',
        version: '1.6',
        author: 'Mihon Contributors',
        licenseName: 'Apache License 2.0',
        licenseText: _apache2Summary,
      ),
      const LibraryLicenseInfo(
        name: 'OkHttp & OkHttp Brotli',
        version: '5.0.0-alpha.14',
        author: 'Square, Inc.',
        licenseName: 'Apache License 2.0',
        licenseText: _apache2Summary,
      ),
      LibraryLicenseInfo(
        name: 'Poppins Font Family',
        version: '4.003',
        author: 'Indian Type Foundry',
        licenseName: 'SIL Open Font License 1.1',
        licenseText: ofl,
      ),
      const LibraryLicenseInfo(
        name: 'RxJava',
        version: '1.3.8',
        author: 'ReactiveX',
        licenseName: 'Apache License 2.0',
        licenseText: _apache2Summary,
      ),
    ];
  }

  /// Loads, merges, and sorts all Dart/Flutter and native open-source licenses.
  static Future<List<LibraryLicenseInfo>> loadAll({
    Stream<LicenseEntry>? licenseStream,
    Future<String> Function(String key)? loadAsset,
  }) async {
    final byName = <String, StringBuffer>{};
    await for (final entry in (licenseStream ?? LicenseRegistry.licenses)) {
      final text = _formatParagraphs(entry.paragraphs);
      if (text.isEmpty) continue;
      for (final pkg in entry.packages) {
        final name = pkg.trim();
        if (name.isEmpty) continue;
        final buffer = byName.putIfAbsent(name, StringBuffer.new);
        if (buffer.isNotEmpty) {
          buffer.write('\n\n---\n\n');
        }
        buffer.write(text);
      }
    }

    String? oflText;
    try {
      final loader = loadAsset ?? rootBundle.loadString;
      oflText = await loader('assets/fonts/OFL.txt');
    } catch (_) {
      oflText = null;
    }

    final merged = <String, LibraryLicenseInfo>{};
    for (final entry in byName.entries) {
      final licenseText = entry.value.toString();
      final meta = _knownPubMetadata[entry.key];
      merged[entry.key.toLowerCase()] = LibraryLicenseInfo(
        name: entry.key,
        version: meta?.version,
        author: meta?.author ?? _extractAuthor(licenseText),
        licenseName: detectLicenseName(licenseText),
        licenseText: licenseText,
      );
    }

    for (final native in nativeAcknowledgements(poppinsOflText: oflText)) {
      merged.putIfAbsent(native.name.toLowerCase(), () => native);
    }

    final result = merged.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  static String _formatParagraphs(Iterable<LicenseParagraph> paragraphs) {
    final lines = <String>[];
    for (final paragraph in paragraphs) {
      final trimmed = paragraph.text.trim();
      if (trimmed.isEmpty) continue;
      if (paragraph.indent == LicenseParagraph.centeredIndent) {
        lines.add(trimmed);
      } else if (paragraph.indent > 0) {
        lines.add('${'  ' * paragraph.indent}$trimmed');
      } else {
        lines.add(trimmed);
      }
    }
    return lines.join('\n\n');
  }

  static String? _extractAuthor(String text) {
    final match = RegExp(
      r'Copyright\s*(?:\(c\)|©)?\s*(?:\d{4}(?:\s*[-–]\s*\d{4})?\s*,?\s*)?([^\n.]+)',
      caseSensitive: false,
    ).firstMatch(text);
    final raw = match?.group(1)?.trim();
    if (raw == null || raw.isEmpty || raw.length > 64) return null;
    if (raw.toLowerCase().contains('all rights reserved')) {
      return raw
          .replaceAll(
            RegExp(r',?\s*all rights reserved.*', caseSensitive: false),
            '',
          )
          .trim();
    }
    return raw;
  }
}
