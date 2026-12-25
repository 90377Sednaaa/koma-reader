import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'mihon_extension_model.dart';
import 'mihon_repo_parser.dart';

/// Result of reading and merging one or more Mihon extension repositories.
class MihonRepoFetchRaw {
  const MihonRepoFetchRaw({
    required this.extensions,
    required this.signaturesByPkg,
    required this.errors,
    this.metadataByRepoUrl = const {},
    this.extensionsByRepoUrl = const {},
    this.signaturesByRepoUrl = const {},
  });

  /// Merged extensions in read order (earlier repositories win duplicates).
  final List<MihonExtension> extensions;

  /// Signing fingerprint of the winning repository per package (null/absent
  /// when the winning repository did not publish a fingerprint).
  final Map<String, String?> signaturesByPkg;

  /// Per-repository failure reasons keyed by repository URL.
  final Map<String, String> errors;

  /// Resolved display metadata (`repo.json` / index name) keyed by configured
  /// repository URL.
  final Map<String, MihonRepoMetadata> metadataByRepoUrl;

  /// Raw extensions per configured repository URL so pinned updates match their
  /// pinned repository even when an earlier repository lists the same package.
  final Map<String, List<MihonExtension>> extensionsByRepoUrl;

  /// Signing fingerprint per configured repository URL.
  final Map<String, String?> signaturesByRepoUrl;
}

class _CachedRepoIndex {
  const _CachedRepoIndex({
    required this.index,
    required this.fetchedAt,
    this.etag,
  });

  final MihonRepoIndex index;
  final DateTime fetchedAt;
  final String? etag;
}

/// Downloads and decodes Mihon extension repository indexes (`index.pb` /
/// JSON fallback) off the UI isolate.
class MihonRepoClient {
  MihonRepoClient({
    required this.dio,
    required this.fallbackFailureFormatter,
    this.cacheTtl = const Duration(minutes: 2),
  });

  final Dio dio;
  final String Function(Object error) fallbackFailureFormatter;
  final Duration cacheTtl;
  final Map<String, _CachedRepoIndex> _indexCache = {};

  /// Clears cached repository indexes (all or a specific repository URL).
  void clearCache([String? repoUrl]) {
    if (repoUrl == null) {
      _indexCache.clear();
      return;
    }
    final normalized = normalizeRepoUrl(repoUrl);
    _indexCache.remove(normalized);
  }

  /// Repository URLs in read order: every user-configured repository in the
  /// order added.
  List<String> repositoryOrder(List<String> configuredRepos, {String? only}) {
    if (only != null) {
      final trimmed = only.trim();
      return trimmed.isEmpty ? const [] : [trimmed];
    }
    return <String>{
      ...configuredRepos.map((url) => url.trim()).where((url) => url.isNotEmpty),
    }.toList();
  }

  /// Reads every repository independently, merges surviving extensions by
  /// package (first repository wins), and records per-repo failures instead
  /// of aborting the whole Discover load.
  Future<MihonRepoFetchRaw> fetchAll(
    List<String> configuredRepos, {
    String? onlyRepoUrl,
    CancelToken? cancelToken,
    bool forceRefresh = false,
    Map<String, MihonRepoMetadata> knownMetadata = const {},
  }) async {
    final byPkg = <String, MihonExtension>{};
    final order = <String>[];
    final signaturesByPkg = <String, String?>{};
    final errors = <String, String>{};
    final metadataByRepoUrl = <String, MihonRepoMetadata>{};
    final extensionsByRepoUrl = <String, List<MihonExtension>>{};
    final signaturesByRepoUrl = <String, String?>{};

    final urls = repositoryOrder(configuredRepos, only: onlyRepoUrl);
    if (cancelToken?.isCancelled != true && urls.isNotEmpty) {
      // Fetch configured repositories concurrently, then merge in configured
      // order so one slow/dead repository never stalls the rest.
      final results = await Future.wait<({String url, MihonRepoIndex? parsed, Object? error})>([
        for (final url in urls)
          () async {
            try {
              final parsed = await fetchOne(
                url,
                cancelToken: cancelToken,
                forceRefresh: forceRefresh,
                knownMetadata: knownMetadata[url] ??
                    knownMetadata[normalizeRepoUrl(url)],
              );
              return (url: url, parsed: parsed, error: null);
            } catch (e) {
              return (url: url, parsed: null, error: e);
            }
          }(),
      ]);
      for (final result in results) {
        final parsed = result.parsed;
        if (parsed == null) {
          errors[result.url] = describeFailure(result.error!);
          continue;
        }
        final meta = parsed.metadata ??
            (parsed.repoName != null && parsed.repoName!.trim().isNotEmpty
                ? MihonRepoMetadata(name: parsed.repoName!.trim())
                : null);
        if (meta != null && !meta.isEmpty) {
          metadataByRepoUrl[result.url] = meta;
        }
        extensionsByRepoUrl[result.url] = parsed.extensions;
        signaturesByRepoUrl[result.url] = parsed.signingFingerprint;
        for (final ext in parsed.extensions) {
          if (byPkg.containsKey(ext.pkg)) continue;
          byPkg[ext.pkg] = ext;
          order.add(ext.pkg);
          signaturesByPkg[ext.pkg] = parsed.signingFingerprint;
        }
      }
    }

    return MihonRepoFetchRaw(
      extensions: [for (final pkg in order) byPkg[pkg]!],
      signaturesByPkg: signaturesByPkg,
      errors: errors,
      metadataByRepoUrl: metadataByRepoUrl,
      extensionsByRepoUrl: extensionsByRepoUrl,
      signaturesByRepoUrl: signaturesByRepoUrl,
    );
  }

  /// Rewrites `github.com/<owner>/<repo>/raw/<branch>/...` to
  /// `raw.githubusercontent.com/<owner>/<repo>/<branch>/...` so pasted GitHub
  /// repo links resolve directly without HTML redirects.
  static String normalizeRepoUrl(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return trimmed;
    final host = uri.host.toLowerCase();
    if (host == 'github.com' || host == 'www.github.com') {
      final seg = uri.pathSegments;
      if (seg.length >= 4 && seg[2] == 'raw') {
        final rawPath = [seg[0], seg[1], ...seg.sublist(3)].join('/');
        return 'https://raw.githubusercontent.com/$rawPath';
      }
    }
    return trimmed;
  }

  /// Ordered index URLs to try for [url]. When an `index.pb` URL 404s (e.g. a
  /// JSON-only third-party repo), `index.min.json` and `index.json` are tried
  /// next. Bare directory URLs and `repo.json` links expand across all three.
  static List<String> candidateIndexUrls(String url) {
    final normalized = normalizeRepoUrl(url);
    final dir = MihonRepoParser.repoDirectoryUrl(normalized);
    if (dir == null) return [normalized];
    final lower = normalized.toLowerCase();
    if (lower.endsWith('/index.pb')) {
      return [normalized, '$dir/index.min.json', '$dir/index.json'];
    }
    if (lower.endsWith('/repo.json') || lower == dir.toLowerCase()) {
      return ['$dir/index.pb', '$dir/index.min.json', '$dir/index.json'];
    }
    return [normalized];
  }

  /// Downloads and decodes one repository index in a background isolate,
  /// using in-memory TTL + ETag caching to avoid redundant downloads.
  Future<MihonRepoIndex> fetchOne(
    String url, {
    CancelToken? cancelToken,
    bool forceRefresh = false,
    MihonRepoMetadata? knownMetadata,
  }) async {
    final cacheKey = normalizeRepoUrl(url);
    final cached = _indexCache[cacheKey];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.fetchedAt) < cacheTtl) {
      return cached.index;
    }

    final candidates = candidateIndexUrls(url);
    Object? lastError;
    bool saw404 = false;

    for (var i = 0; i < candidates.length; i++) {
      final candidateUrl = candidates[i];
      try {
        final headers = <String, dynamic>{};
        if (cached?.etag != null && cached!.etag!.isNotEmpty) {
          headers['If-None-Match'] = cached.etag;
        }
        final response = await dio.get<List<int>>(
          candidateUrl,
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.bytes,
            headers: headers.isEmpty ? null : headers,
            validateStatus: (status) =>
                status != null && ((status >= 200 && status < 300) || status == 304),
          ),
        );
        if (response.statusCode == 304 && cached != null) {
          _indexCache[cacheKey] = _CachedRepoIndex(
            index: cached.index,
            fetchedAt: DateTime.now(),
            etag: cached.etag,
          );
          return cached.index;
        }
        final data = response.data;
        if (data == null || data.isEmpty) {
          throw StateError('empty repository index');
        }
        final bytes = data is Uint8List ? data : Uint8List.fromList(data);
        final parsed = await _parseIndexInIsolate(bytes, candidateUrl);
        if (parsed.extensions.isEmpty) {
          throw StateError('no extensions in the repository index');
        }

        // Best-effort sibling `repo.json` lookup only when fingerprint or
        // display metadata isn't already known.
        final enriched = await _enrichFromRepoJson(
          parsed,
          candidateUrl,
          cancelToken: cancelToken,
          knownMetadata: knownMetadata ?? cached?.index.metadata,
        );
        final etag = response.headers.value('etag');
        _indexCache[cacheKey] = _CachedRepoIndex(
          index: enriched,
          fetchedAt: DateTime.now(),
          etag: etag,
        );
        return enriched;
      } on DioException catch (e) {
        lastError = e;
        if (e.response?.statusCode == 404 && i < candidates.length - 1) {
          saw404 = true;
          continue;
        }
        if (saw404) {
          throw StateError('HTTP 404 (no index.pb or index.min.json found)');
        }
        rethrow;
      }
    }

    if (saw404) {
      throw StateError('HTTP 404 (no index.pb or index.min.json found)');
    }
    throw lastError ?? StateError('no extensions in the repository index');
  }

  /// Best-effort fetch of sibling `repo.json` metadata (`name`, `shortName`,
  /// `website`, `icon`) for a repository URL so the Extension Repositories
  /// sheet can display the real repository name and logo immediately after
  /// adding a repository.
  Future<MihonRepoMetadata?> fetchRepoMetadata(
    String repoUrl, {
    CancelToken? cancelToken,
  }) async {
    final normalized = normalizeRepoUrl(repoUrl);
    final dir = MihonRepoParser.repoDirectoryUrl(normalized);
    if (dir == null) return null;
    try {
      final response = await dio.get<List<int>>(
        '$dir/repo.json',
        cancelToken: cancelToken,
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) return null;
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (decoded is! Map) return null;
      final meta = decoded['meta'] is Map
          ? Map<String, dynamic>.from(decoded['meta'] as Map)
          : Map<String, dynamic>.from(decoded);
      final parsed = MihonRepoMetadata.fromJson(meta);
      return parsed.isEmpty ? null : parsed;
    } catch (_) {
      return null;
    }
  }

  Future<MihonRepoIndex> _enrichFromRepoJson(
    MihonRepoIndex parsed,
    String indexUrl, {
    CancelToken? cancelToken,
    MihonRepoMetadata? knownMetadata,
  }) async {
    final needsFingerprint = parsed.signingFingerprint == null ||
        parsed.signingFingerprint!.trim().isEmpty;
    final seededMeta = parsed.metadata ?? knownMetadata;
    final needsName =
        (parsed.repoName == null || parsed.repoName!.trim().isEmpty) &&
            (seededMeta?.displayName?.isEmpty ?? true);
    final needsMetadata = seededMeta == null || seededMeta.isEmpty;

    String? metaName = parsed.repoName ?? seededMeta?.displayName;
    String? metaFingerprint = parsed.signingFingerprint;
    MihonRepoMetadata? repoMetadata = seededMeta;

    if (needsMetadata || needsFingerprint || needsName) {
      final dir = MihonRepoParser.repoDirectoryUrl(indexUrl);
      if (dir != null) {
        try {
          final response = await dio.get<List<int>>(
            '$dir/repo.json',
            cancelToken: cancelToken,
            options: Options(responseType: ResponseType.bytes),
          );
          final bytes = response.data;
          if (bytes != null && bytes.isNotEmpty) {
            final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
            if (decoded is Map) {
              final meta = decoded['meta'] is Map
                  ? Map<String, dynamic>.from(decoded['meta'] as Map)
                  : Map<String, dynamic>.from(decoded);
              final parsedMeta = MihonRepoMetadata.fromJson(meta);
              if (!parsedMeta.isEmpty) {
                repoMetadata = repoMetadata?.mergeWith(parsedMeta) ?? parsedMeta;
              }
              if (needsName) {
                final name = parsedMeta.displayName;
                if (name != null && name.isNotEmpty) metaName = name;
              }
              if (needsFingerprint) {
                final fp = (meta['signingKeyFingerprint'] ?? meta['signingKey'])
                    ?.toString()
                    .trim();
                if (fp != null && fp.isNotEmpty) metaFingerprint = fp;
              }
            }
          }
        } catch (_) {
          // Optional metadata file: absence or network errors never fail the index.
        }
      }
    }

    final providerName = repoMetadata?.providerName ??
        metaName ??
        MihonRepoMetadata.deriveProviderNameFromUrl(indexUrl);
    final shortName = repoMetadata?.shortName?.trim();
    final hasPreferredShortName = shortName != null && shortName.isNotEmpty;

    final stampedExtensions = providerName != null && providerName.isNotEmpty
        ? [
            for (final ext in parsed.extensions)
              if (ext.repoName == null || ext.repoName!.trim().isEmpty)
                ext.copyWith(repoName: providerName)
              else if (hasPreferredShortName &&
                  ext.repoName!.trim() != shortName &&
                  ext.repoName!.contains('.'))
                ext.copyWith(repoName: shortName)
              else
                ext,
          ]
        : parsed.extensions;

    return MihonRepoIndex(
      stampedExtensions,
      signingFingerprint: metaFingerprint,
      repoName: metaName,
      metadata: repoMetadata ??
          (metaName != null && metaName.isNotEmpty
              ? MihonRepoMetadata(name: metaName)
              : null),
    );
  }

  /// Short, displayable reason a repository could not be read.
  String describeFailure(Object error) {
    if (error is DioException) {
      final status = error.response?.statusCode;
      if (status != null) return 'HTTP $status';
      return switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.transformTimeout =>
          'timed out',
        DioExceptionType.connectionError => 'network unreachable',
        DioExceptionType.badCertificate => 'bad certificate',
        DioExceptionType.badResponse => 'bad response',
        DioExceptionType.cancel => 'cancelled',
        DioExceptionType.unknown => 'network error',
      };
    }
    if (error is StateError) {
      final message = error.message.trim();
      if (message.isNotEmpty) return message;
    }
    return fallbackFailureFormatter(error);
  }
}

/// Top-level helper so `Isolate.run` never captures an instance reference.
Future<MihonRepoIndex> _parseIndexInIsolate(Uint8List bytes, String repoUrl) =>
    Isolate.run(() => MihonRepoParser.parseIndex(bytes, repoUrl: repoUrl));
