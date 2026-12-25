import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'mihon_extension_model.dart';

/// Internal representation of a decoded protobuf wire field.
class _ProtoField {
  final int number;
  final int wireType;
  final int varint;
  final Uint8List bytes;

  const _ProtoField(this.number, this.wireType, this.varint, this.bytes);
}

/// Result of decoding one repository index.
///
/// The repo-level signing fingerprint (extension repo top-level field 3, Mihon v2
/// `signingKey`, or sibling `repo.json`) travels here so the install trust
/// chain enforces it without re-parsing the bytes.
class MihonRepoIndex {
  const MihonRepoIndex(
    this.extensions, {
    this.signingFingerprint,
    this.repoName,
    this.metadata,
  });

  final List<MihonExtension> extensions;
  final String? signingFingerprint;
  final String? repoName;
  final MihonRepoMetadata? metadata;
}

/// Dual-format repository index decoder for Tachiyomi / Mihon extensions.
///
/// Supports:
/// 1. Official extension repo / Mihon v2 gzipped Protocol Buffers (`index.pb`) with field 101.
/// 2. Raw uncompressed Protocol Buffers.
/// 3. Legacy/custom JSON array repository indexes (`index.min.json`).
/// 4. Modern Mihon v2 JSON object repository indexes (`index.json`).
class MihonRepoParser {
  const MihonRepoParser._();

  /// Parses bytes returned from an extension repository index.
  static List<MihonExtension> parse(List<int> rawBytes, {String? repoUrl}) =>
      parseIndex(rawBytes, repoUrl: repoUrl).extensions;

  /// Upper bound on decoded repository index bytes (guards against gzip bombs).
  static const int maxIndexBytes = 20 * 1024 * 1024;

  /// Parses bytes and also exposes the repo-level signing fingerprint and name.
  static MihonRepoIndex parseIndex(List<int> rawBytes, {String? repoUrl}) {
    if (rawBytes.isEmpty || rawBytes.length > maxIndexBytes) {
      return const MihonRepoIndex([]);
    }

    // 1. Decompress if GZIP compressed (magic header 0x1F, 0x8B)
    List<int> data = rawBytes;
    if (rawBytes.length >= 2 && rawBytes[0] == 0x1f && rawBytes[1] == 0x8b) {
      try {
        final decoded = gzip.decode(rawBytes);
        if (decoded.length > maxIndexBytes) return const MihonRepoIndex([]);
        data = decoded;
      } catch (_) {
        data = rawBytes;
      }
    }

    final repoDir = repoDirectoryUrl(repoUrl);

    // 2. Try parsing Protobuf (extension repo index.pb contains field 101)
    try {
      final index = _tryParseProtobufIndex(data, repoDir: repoDir);
      if (index.extensions.isNotEmpty || index.signingFingerprint != null) {
        return index;
      }
    } catch (_) {
      // Fall through to JSON
    }

    // 3. Fallback to JSON decoding (`index.min.json` array or v2 `index.json` object)
    try {
      final text = utf8.decode(data, allowMalformed: true).trim();
      final decoded = jsonDecode(text);
      if (decoded is List) {
        final extensions = decoded
            .whereType<Map>()
            .map(
              (item) => _parseJsonRepoEntry(
                Map<String, dynamic>.from(item),
                repoDir,
              ),
            )
            .toList();
        if (extensions.isNotEmpty) return MihonRepoIndex(extensions);
      } else if (decoded is Map) {
        final parsed = _parseJsonObjectIndex(
          Map<String, dynamic>.from(decoded),
          repoDir,
        );
        if (parsed.extensions.isNotEmpty) return parsed;
      }
    } catch (_) {}

    return const MihonRepoIndex([]);
  }

  /// Extracts the directory base URL (without trailing slash) for a repo URL.
  static String? repoDirectoryUrl(String? repoUrl) {
    if (repoUrl == null || repoUrl.trim().isEmpty) return null;
    final trimmed = repoUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) return null;
    if (trimmed.endsWith('/')) {
      final stripped = trimmed.substring(0, trimmed.length - 1);
      return stripped.length > uri.scheme.length + 2 ? stripped : null;
    }
    final lastSlash = trimmed.lastIndexOf('/');
    if (lastSlash <= uri.scheme.length + 2) return null;
    final lastSegment = trimmed.substring(lastSlash + 1).toLowerCase();
    // Directory-style repo URLs without a filename keep their full path.
    if (!lastSegment.contains('.')) return trimmed;
    return trimmed.substring(0, lastSlash);
  }

  static MihonRepoIndex _parseJsonObjectIndex(
    Map<String, dynamic> decoded,
    String? repoDir,
  ) {
    final meta = decoded['meta'] is Map
        ? Map<String, dynamic>.from(decoded['meta'] as Map)
        : const <String, dynamic>{};
    final rawRepoName =
        (decoded['name'] ?? meta['name'])?.toString().trim() ?? '';
    final repoName = rawRepoName.isEmpty ? null : rawRepoName;

    final rawFingerprint = (decoded['signingKey'] ??
            decoded['signingKeyFingerprint'] ??
            meta['signingKeyFingerprint'] ??
            meta['signingKey'])
        ?.toString()
        .trim();
    final signingFingerprint =
        rawFingerprint == null || rawFingerprint.isEmpty ? null : rawFingerprint;

    final extListContainer = decoded['extensionList'];
    final rawExtensions = extListContainer is Map
        ? extListContainer['extensions']
        : decoded['extensions'];
    if (rawExtensions is! List) return const MihonRepoIndex([]);

    final extensions = rawExtensions
        .whereType<Map>()
        .map(
          (item) => _parseJsonRepoEntry(
            Map<String, dynamic>.from(item),
            repoDir,
            repoName: repoName,
          ),
        )
        .where((e) => e.pkg.isNotEmpty && e.name.isNotEmpty)
        .toList();

    return MihonRepoIndex(
      extensions,
      signingFingerprint: signingFingerprint,
      repoName: repoName,
    );
  }

  /// Normalizes a legacy/custom Tachiyomi JSON array entry or Mihon v2 JSON
  /// object extension entry:
  /// - Supports both `pkg`/`packageName`, `resources.{apkUrl,iconUrl,jarUrl}`,
  ///   and `contentWarning` (`CONTENT_WARNING_SAFE`/`MIXED`/`NSFW`).
  /// - Maps legacy `nsfw` (`0`/`false` -> 1 SAFE, `1`/`true` -> 3 NSFW) into
  ///   Koma's 1=SAFE / 2=MIXED / 3=NSFW enum.
  /// - Resolves relative `apk` filenames against `<repoDir>/apk/<apk>` and
  ///   relative/missing `iconUrl` against `<repoDir>/icon/<pkg>.png`.
  static MihonExtension _parseJsonRepoEntry(
    Map<String, dynamic> item,
    String? repoDir, {
    String? repoName,
  }) {
    final normalized = Map<String, dynamic>.from(item);

    // Map Mihon v2 package/version fields when legacy keys are absent.
    normalized['pkg'] ??= normalized['packageName'];
    normalized['version'] ??= normalized['versionName'];
    normalized['code'] ??= normalized['versionCode'];

    final resources = normalized['resources'];
    if (resources is Map) {
      normalized['apk'] ??= resources['apkUrl'];
      normalized['iconUrl'] ??= resources['iconUrl'];
      normalized['companionUrl'] ??= resources['jarUrl'];
    }

    // Normalize sources (`language` -> `lang`, `homeUrl` -> `baseUrl`).
    final rawSources = normalized['sources'];
    if (rawSources is List) {
      normalized['sources'] = [
        for (final s in rawSources)
          if (s is Map)
            <String, dynamic>{
              ...Map<String, dynamic>.from(s),
              'lang': (s['lang'] ?? s['language'])?.toString() ?? '',
              'baseUrl': (s['baseUrl'] ?? s['homeUrl'])?.toString() ?? '',
            },
      ];
    }

    // Derive extension-level language for Mihon v2 entries that omit `lang`.
    if ((normalized['lang']?.toString().trim() ?? '').isEmpty) {
      final explicitLanguage = normalized['language']?.toString().trim();
      String derivedLang = explicitLanguage ?? '';
      if (derivedLang.isEmpty && normalized['sources'] is List) {
        final sList = normalized['sources'] as List;
        if (sList.length == 1 && sList.first is Map) {
          derivedLang = (sList.first as Map)['lang']?.toString() ?? '';
        } else if (sList.length > 1) {
          final langs = sList
              .whereType<Map>()
              .map((s) => s['lang']?.toString() ?? '')
              .where((l) => l.isNotEmpty)
              .toSet();
          derivedLang = langs.length == 1 ? langs.first : 'all';
        }
      }
      if (derivedLang.isEmpty || derivedLang == 'all') {
        final pkgParts = (normalized['pkg']?.toString() ?? '').split('.');
        if (pkgParts.length >= 5) {
          derivedLang = pkgParts[4];
        }
      }
      normalized['lang'] = derivedLang.isNotEmpty ? derivedLang : 'en';
    }

    // Map Mihon v2 `contentWarning` or legacy `nsfw` flag.
    final contentWarning =
        normalized['contentWarning']?.toString().toUpperCase();
    if (contentWarning == 'CONTENT_WARNING_NSFW') {
      normalized['nsfw'] = 3;
    } else if (contentWarning == 'CONTENT_WARNING_MIXED') {
      normalized['nsfw'] = 2;
    } else if (contentWarning == 'CONTENT_WARNING_SAFE') {
      normalized['nsfw'] = 1;
    } else {
      final rawNsfw = normalized['nsfw'];
      if (rawNsfw is bool) {
        normalized['nsfw'] = rawNsfw ? 3 : 1;
      } else if (rawNsfw is num) {
        final code = rawNsfw.toInt();
        if (code == 0) {
          normalized['nsfw'] = 1;
        } else if (code == 1) {
          normalized['nsfw'] = 3;
        }
      }
    }

    if (repoDir != null) {
      final rawApk = normalized['apk']?.toString().trim();
      if (rawApk != null &&
          rawApk.isNotEmpty &&
          !rawApk.startsWith('http://') &&
          !rawApk.startsWith('https://')) {
        final cleanApk = rawApk.startsWith('/') ? rawApk.substring(1) : rawApk;
        normalized['apk'] = cleanApk.startsWith('apk/')
            ? '$repoDir/$cleanApk'
            : '$repoDir/apk/$cleanApk';
      }

      final rawIcon = normalized['iconUrl']?.toString().trim();
      final pkg = normalized['pkg']?.toString().trim() ?? '';
      if (rawIcon == null || rawIcon.isEmpty) {
        if (pkg.isNotEmpty) {
          normalized['iconUrl'] = '$repoDir/icon/$pkg.png';
        }
      } else if (!rawIcon.startsWith('http://') &&
          !rawIcon.startsWith('https://')) {
        final cleanIcon =
            rawIcon.startsWith('/') ? rawIcon.substring(1) : rawIcon;
        normalized['iconUrl'] = '$repoDir/$cleanIcon';
      }
    }

    if (repoName != null && repoName.isNotEmpty) {
      normalized['repoName'] ??= repoName;
    }

    return MihonExtension.fromJson(normalized);
  }

  static MihonRepoIndex _tryParseProtobufIndex(
    List<int> data, {
    String? repoDir,
  }) {
    final topFields = _readProtoFields(data);

    // extension repo index.pb top level contains field 101 holding repeated
    // extension wrappers. There may be more than one wrapper (the live repo
    // occasionally splits the list), so every wrapper is decoded.
    final f101 = topFields.where((f) => f.number == 101).toList();
    if (f101.isEmpty) return const MihonRepoIndex([]);

    // Top-level field 3 is the repo signing SHA-256 (exposed for the trust
    // chain). It is repo-wide, not per-extension.
    String? signingFingerprint;
    final f3 = topFields.where((f) => f.number == 3).firstOrNull;
    if (f3 != null) {
      final fp = _utf8String(f3.bytes).trim();
      if (fp.isNotEmpty) signingFingerprint = fp;
    }

    final results = <MihonExtension>[];
    for (final wrapper in f101) {
      final rawExtensions = _readProtoFields(wrapper.bytes);
      for (final item in rawExtensions) {
        if (item.wireType != 2) continue;
        final ext = _parseExtensionRecord(item.bytes, repoDir: repoDir);
        if (ext != null) results.add(ext);
      }
    }

    return MihonRepoIndex(results, signingFingerprint: signingFingerprint);
  }

  /// Decodes a single extension record (a field-101 submessage) or returns
  /// null when it lacks the name/package identity required to be useful.
  static MihonExtension? _parseExtensionRecord(
    Uint8List data, {
    String? repoDir,
  }) {
    final fields = _readProtoFields(data);

    String name = '';
    String pkg = '';
    String versionName = '';
    int versionCode = 0;
    bool isNsfw = false;
    int nsfw = 0;
    String? apkUrl;
    String? iconUrl;
    String? companionUrl;
    String extensionLib = '';
    final sources = <MihonSourceInfo>[];

    for (final f in fields) {
      switch (f.number) {
        case 1:
          name = _utf8String(f.bytes);
          break;
        case 2:
          pkg = _utf8String(f.bytes);
          break;
        case 3:
          // Asset submessage: f1=apkUrl, f2=iconUrl, f501=companion .jar
          final assetFields = _readProtoFields(f.bytes);
          for (final af in assetFields) {
            if (af.number == 1) apkUrl = _utf8String(af.bytes);
            if (af.number == 2) iconUrl = _utf8String(af.bytes);
            if (af.number == 501) companionUrl = _utf8String(af.bytes);
          }
          break;
        case 4:
          // tachiyomix.extensionLib declared by the APK manifest ('1.6').
          extensionLib = _utf8String(f.bytes);
          break;
        case 5:
          versionCode = f.varint;
          break;
        case 6:
          versionName = _utf8String(f.bytes);
          break;
        case 7:
          nsfw = f.varint;
          isNsfw = f.varint == 3;
          break;
        case 8:
          // Source submessage: f1=id, f2=name, f3=lang, f4=baseUrl
          final sFields = _readProtoFields(f.bytes);
          String sId = '';
          String sName = '';
          String sLang = 'all';
          String sBaseUrl = '';
          for (final sf in sFields) {
            if (sf.number == 1) {
              sId = sf.varint != 0 ? sf.varint.toString() : _utf8String(sf.bytes);
            }
            if (sf.number == 2) sName = _utf8String(sf.bytes);
            if (sf.number == 3) sLang = _utf8String(sf.bytes);
            if (sf.number == 4) sBaseUrl = _utf8String(sf.bytes);
          }
          if (sName.isNotEmpty || sId.isNotEmpty) {
            sources.add(MihonSourceInfo(
              id: sId,
              name: sName.isNotEmpty ? sName : name,
              lang: sLang,
              baseUrl: sBaseUrl,
            ));
          }
          break;
      }
    }

    if (pkg.isNotEmpty && name.isNotEmpty) {
      // Resolve relative APK / icon URLs against repo directory (matching JSON).
      if (repoDir != null) {
        final rawApk = apkUrl?.trim();
        if (rawApk != null &&
            rawApk.isNotEmpty &&
            !rawApk.startsWith('http://') &&
            !rawApk.startsWith('https://')) {
          final cleanApk =
              rawApk.startsWith('/') ? rawApk.substring(1) : rawApk;
          apkUrl = cleanApk.startsWith('apk/')
              ? '$repoDir/$cleanApk'
              : '$repoDir/apk/$cleanApk';
        }
        final rawIcon = iconUrl?.trim();
        if (rawIcon == null || rawIcon.isEmpty) {
          iconUrl = '$repoDir/icon/$pkg.png';
        } else if (!rawIcon.startsWith('http://') &&
            !rawIcon.startsWith('https://')) {
          final cleanIcon =
              rawIcon.startsWith('/') ? rawIcon.substring(1) : rawIcon;
          iconUrl = '$repoDir/$cleanIcon';
        }
      }

      // Derive lang across ALL sources (multi-language extensions become 'all').
      final distinctLangs = sources
          .map((s) => s.lang.trim().toLowerCase())
          .where((l) => l.isNotEmpty)
          .toSet();
      String lang;
      if (distinctLangs.length > 1 || distinctLangs.contains('all')) {
        lang = 'all';
      } else if (distinctLangs.length == 1) {
        lang = distinctLangs.first;
      } else {
        final parts = pkg.split('.');
        lang = parts.length >= 5 ? parts[4] : 'en';
      }
      if (lang.isEmpty) lang = 'en';

      final cleanName = stripExtensionNamePrefix(name);
      return MihonExtension(
        pkg: pkg,
        name: cleanName,
        versionName: versionName,
        versionCode: versionCode,
        apk: apkUrl,
        iconUrl: iconUrl,
        companionUrl: companionUrl,
        lang: lang,
        isNsfw: isNsfw,
        nsfw: nsfw,
        extensionLib: extensionLib,
        sources: sources,
      );
    }
    return null;
  }

  static List<_ProtoField> _readProtoFields(List<int> data) {
    final fields = <_ProtoField>[];
    final view = data is Uint8List ? data : Uint8List.fromList(data);
    int i = 0;
    while (i < view.length) {
      int key = 0;
      int shift = 0;
      while (true) {
        if (i >= view.length || shift > 63) return fields;
        final b = view[i++];
        key |= (b & 0x7F) << shift;
        if ((b & 0x80) == 0) break;
        shift += 7;
      }
      final wire = key & 0x07;
      final number = key >> 3;

      if (wire == 0) {
        int val = 0;
        int vshift = 0;
        while (true) {
          if (i >= view.length || vshift > 63) return fields;
          final b = view[i++];
          val |= (b & 0x7F) << vshift;
          if ((b & 0x80) == 0) break;
          vshift += 7;
        }
        fields.add(_ProtoField(number, wire, val, Uint8List(0)));
      } else if (wire == 2) {
        int len = 0;
        int lshift = 0;
        while (true) {
          if (i >= view.length || lshift > 28) return fields;
          final b = view[i++];
          len |= (b & 0x7F) << lshift;
          if ((b & 0x80) == 0) break;
          lshift += 7;
        }
        if (len < 0 || len > view.length - i) return fields;
        final sub = Uint8List.sublistView(view, i, i + len);
        fields.add(_ProtoField(number, wire, 0, sub));
        i += len;
      } else if (wire == 1) {
        // fixed64: skip 8 bytes without truncating the rest of the record.
        if (8 > view.length - i) return fields;
        i += 8;
      } else if (wire == 5) {
        // fixed32: skip 4 bytes without truncating the rest of the record.
        if (4 > view.length - i) return fields;
        i += 4;
      } else {
        // Unknown or group wire type (3/4) or reserved (6/7): bail safely to
        // avoid misinterpreting the stream. A well-formed repo index only
        // uses varint / length-delimited / fixed32 / fixed64 at this level.
        break;
      }
    }
    return fields;
  }

  static String _utf8String(List<int> bytes) {
    if (bytes.isEmpty) return '';
    try {
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return '';
    }
  }
}
