import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chapter_prewarm_service.dart';
import '../crash_log_service.dart';
import '../update_notification_service.dart';
import 'mihon_native_image_provider.dart';
import 'mihon_extension_model.dart';
import 'mihon_memo_store.dart';
import 'mihon_page_list_cache.dart';
import 'mihon_preferences.dart';
import 'mihon_repo_client.dart';
import 'mihon_repo_url.dart';

/// A typed Mihon channel failure: the native host replied an error for a
/// source call (the source threw, or its guard window elapsed). Carries the
/// human-readable reason so the UI's error states render it instead of a
/// bare "no results" - a source failure must never be indistinguishable
/// from an empty result.
class MihonSourceCallException implements Exception {
  const MihonSourceCallException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Outcome of merging raw `listExtensions` payloads with the persisted
/// repository source cache.
///
/// Kept pure and top-level so the Android-only channel path stays testable on
/// any host platform.
@visibleForTesting
class InstalledMergeResult {
  const InstalledMergeResult(this.extensions, {required this.discoveredSources});

  final List<MihonExtension> extensions;

  /// True when at least one package resolved native sources, i.e. the cache
  /// learned something worth persisting.
  final bool discoveredSources;
}

/// Merges native extension payloads with the repo-index source cache.
///
/// Native sources win. When the native host could not instantiate any source
/// (unsupported API, class-load failure) the entry is backfilled from
/// [cache] so the extension stays selectable, and any `sourcesError` travels
/// through untouched so the UI can explain why it is dead.
@visibleForTesting
InstalledMergeResult mergeInstalledExtensions(
  List<dynamic> raw,
  Map<String, List<MihonSourceInfo>> cache,
) {
  var discoveredSources = false;
  final extensions = raw.map((item) {
    var ext = MihonExtension.fromJson(Map<String, dynamic>.from(item as Map));
    if (ext.sources.isEmpty) {
      final fallbackSources = cache[ext.pkg];
      if (fallbackSources != null && fallbackSources.isNotEmpty) {
        ext = ext.copyWith(sources: fallbackSources);
      }
    } else {
      cache[ext.pkg] = ext.sources;
      discoveredSources = true;
    }
    return ext;
  }).toList();

  return InstalledMergeResult(extensions, discoveredSources: discoveredSources);
}

/// Result of one `getFilters` call against the native extension host.
///
/// The host serializes the whole filter tree every time, so [error] is the only
/// reason an extension "has no filters" when it really has some.
class MihonFilterFetch {
  const MihonFilterFetch({this.filters = const [], this.error});

  final List<MihonFilter> filters;
  final String? error;

  bool get hasError => error != null;
}

/// Outcome of reading every configured extension repository.
///
/// One repo failing (offline, HTTP 404, an index that is not a repository)
/// used to abort the whole Discover load. Each repo is now read on its own:
/// the survivors merge into [extensions] and every failure lands in [errors],
/// so the tab can render partial results and still name what is missing.
class MihonRepositoryFetch {
  const MihonRepositoryFetch({
    this.extensions = const [],
    this.errors = const {},
  });

  final List<MihonExtension> extensions;

  /// Repository URL -> short displayable reason it produced nothing.
  final Map<String, String> errors;

  bool get hasErrors => errors.isNotEmpty;
  bool get isEmpty => extensions.isEmpty;
}

/// Service managing Mihon / Tachiyomi extension packages and bridging
/// calls between Flutter and the Android ART native extension host.
class MihonExtensionService extends ChangeNotifier {
  MihonExtensionService({
    MethodChannel? channel,
    Dio? dio,
    Map<String, Duration>? channelTimeouts,
    MihonMemoStore? memoStore,
    UpdateNotificationService? notificationService,
  })  : _channel = channel ?? const MethodChannel('koma/mihon_extension'),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 20),
              ),
            ),
        _channelTimeouts = channelTimeouts ?? _defaultChannelTimeouts,
        _memoStore = memoStore ?? MihonMemoStore(),
        _notificationService =
            notificationService ?? UpdateNotificationService.instance,
        _hasCustomDio = dio != null {
    // The cold memo layer loads best-effort at construction so the proxies'
    // store fallbacks are warm by the time a detail screen opens.
    unawaited(_memoStore.load());
  }

  /// Dart-side backstop timeout per channel method.
  ///
  /// Every `invokeMethod` in this service is wrapped in `.timeout()` so a
  /// wedged platform channel can never hang a widget forever. The durations
  /// are the native `withTimeoutOrNull` guard in `MihonMethodChannelHandler`
  /// PLUS a 10s margin, so the NATIVE guard normally fires first and the Dart
  /// timeout only catches a channel that never answers at all:
  ///
  /// - browse (`getPopular`/`getLatest`/`search`): native 15s -> Dart 25s
  /// - details/chapters/pages/filters/headers: native 20s -> Dart 30s
  /// - cache/cookies: native 10s -> Dart 20s
  /// - `listExtensions`, `installExtension` and `uninstallExtension` have NO
  ///   native guard (verified 2026-11-07); their Dart timeout is the only one,
  ///   so install gets a generous 60s (dex validation is slow on low-end
  ///   phones) and the other two 20s.
  static const Map<String, Duration> _defaultChannelTimeouts = {
    'listExtensions': Duration(seconds: 20),
    'extractExtensionIconToFile': Duration(seconds: 15),
    'installExtension': Duration(seconds: 60),
    'uninstallExtension': Duration(seconds: 20),
    'getPopular': Duration(seconds: 25),
    'getLatest': Duration(seconds: 25),
    'search': Duration(seconds: 25),
    'getDetails': Duration(seconds: 30),
    'getChapters': Duration(seconds: 30),
    'getPages': Duration(seconds: 30),
    'resolvePageUrl': Duration(seconds: 25),
    'resolvePageUrls': Duration(seconds: 30),
    'evictPageUrl': Duration(seconds: 10),
    'fetchImageToFile': Duration(seconds: 40),
    'cancelImageFetches': Duration(seconds: 10),
    'getFilters': Duration(seconds: 30),
    'getImageHeaders': Duration(seconds: 30),
    'clearCache': Duration(seconds: 20),
    'flushCookies': Duration(seconds: 20),
    'clearCookies': Duration(seconds: 20),
    'getHttpCacheSize': Duration(seconds: 15),
    'getNativeImageCacheBytes': Duration(seconds: 15),
    'clearNativeImagePool': Duration(seconds: 20),
    'getDohProvider': Duration(seconds: 15),
    'setDohProvider': Duration(seconds: 15),
    'getSourcePreferences': Duration(seconds: 20),
    'setSourcePreference': Duration(seconds: 20),
    'clickSourcePreference': Duration(seconds: 20),
    // native solve guard 25s -> Dart 35s; cookie read is a simple jar lookup.
    'solveCloudflare': Duration(seconds: 35),
    'finalizeWebViewSolve': Duration(seconds: 15),
    'getCookieHeader': Duration(seconds: 20),
  };

  /// The documented default backstop durations, for contract tests.
  @visibleForTesting
  static Map<String, Duration> get channelTimeouts =>
      Map.unmodifiable(_defaultChannelTimeouts);

  static MihonExtensionService instance = MihonExtensionService();

  @visibleForTesting
  static void setInstanceForTesting(MihonExtensionService testInstance) {
    instance = testInstance;
  }

  @visibleForTesting
  static bool debugMockAndroid = false;

  /// True on Android devices or when [debugMockAndroid] is enabled in tests.
  static bool get isNativeAndroidHost => Platform.isAndroid || debugMockAndroid;

  final MethodChannel _channel;
  final Dio _dio;
  final bool _hasCustomDio;
  final UpdateNotificationService _notificationService;

  /// Per-instance backstop durations; tests override with short values.
  final Map<String, Duration> _channelTimeouts;

  /// Persistent cold layer for extension memo state. Records every
  /// details/chapters memo the host serializes out and supplies the
  /// fallback value when a proxy caller passes no explicit memo.
  final MihonMemoStore _memoStore;

  /// The store behind this service; the backup screen exports/seeds it.
  MihonMemoStore get memoStore => _memoStore;

  Duration _timeoutFor(String method) =>
      _channelTimeouts[method] ?? const Duration(seconds: 30);

  final MihonPreferences _prefs = MihonPreferences();
  late final MihonRepoClient _repoClient = MihonRepoClient(
    dio: _dio,
    fallbackFailureFormatter: describeFailure,
  );

  final Map<String, List<MihonSourceInfo>> _repoSourcesByPkg = {};
  final Map<String, String> _repoNamesByPkg = {};
  final Map<String, MihonRepoMetadata> _repoMetadataByUrl = {};
  final Set<String> _repoMetadataInFlight = {};

  /// Historical sourceId -> name mapping preserved across uninstalls so library
  /// entries from removed extensions still display a human-readable source name.
  final Map<String, String> _historicalSourceNames = {};

  /// In-memory PNG icon cache (`pkg -> bytes`) backed by persistent files under
  /// `<appSupport>/source_icons/` so Home source logos render on Frame 0
  /// without decoding every installed extension APK during cold boot.
  final Map<String, Uint8List> _cachedIconBytesByPkg = {};
  final Set<String> _missingIconDiskLookups = {};
  final Set<String> _attemptedFullIconPkgs = {};
  Future<void>? _inFlightFullIconLoad;
  Future<void>? _inFlightDiskHydration;

  @visibleForTesting
  Directory? debugIconCacheDir;

  static String _sanitizeIconFilePrefix(String pkg) =>
      pkg.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

  Future<Directory?> _resolveIconCacheDir({bool create = false}) async {
    if (debugIconCacheDir != null) {
      if (create && !await debugIconCacheDir!.exists()) {
        await debugIconCacheDir!.create(recursive: true);
      }
      return debugIconCacheDir;
    }
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}${Platform.pathSeparator}source_icons');
      if (create && !await dir.exists()) {
        await dir.create(recursive: true);
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  /// Cached PNG bytes for [pkg], if already hydrated in memory.
  Uint8List? cachedIconBytesFor(String pkg) => _cachedIconBytesByPkg[pkg];

  Future<void> _persistIconBytes(
    String pkg,
    int versionCode,
    Uint8List bytes,
  ) async {
    if (bytes.isEmpty) return;
    _cachedIconBytesByPkg[pkg] = bytes;
    _missingIconDiskLookups.remove(pkg);
    _attemptedFullIconPkgs.remove(pkg);
    final dir = await _resolveIconCacheDir(create: true);
    if (dir == null) return;
    try {
      final prefix = '${_sanitizeIconFilePrefix(pkg)}_';
      final targetName = '$prefix$versionCode.png';
      final targetFile = File('${dir.path}${Platform.pathSeparator}$targetName');
      // Skip redundant flushed writes & directory scans when this version's
      // icon is already persisted on disk.
      if (await targetFile.exists() && await targetFile.length() > 0) {
        return;
      }
      await targetFile.writeAsBytes(bytes, flush: true);
      // Prune stale versioned icons for the same package.
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.last;
          if (name.startsWith(prefix) && name != targetName) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _deleteCachedIconsForPkg(String pkg) async {
    _cachedIconBytesByPkg.remove(pkg);
    _missingIconDiskLookups.remove(pkg);
    _attemptedFullIconPkgs.remove(pkg);
    final dir = await _resolveIconCacheDir();
    if (dir == null) return;
    try {
      if (!await dir.exists()) return;
      final prefix = '${_sanitizeIconFilePrefix(pkg)}_';
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final name = entity.uri.pathSegments.last;
          if (name.startsWith(prefix)) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _hydrateCachedIconsFromDisk() {
    return _inFlightDiskHydration ??= _doHydrateCachedIconsFromDisk()
        .whenComplete(() => _inFlightDiskHydration = null);
  }

  Future<void> _doHydrateCachedIconsFromDisk() async {
    if (_installed.isEmpty) return;
    final dir = await _resolveIconCacheDir();
    if (dir == null) return;
    try {
      if (!await dir.exists()) return;
      var updated = false;
      final nextInstalled = List<MihonExtension>.of(_installed);
      for (var i = 0; i < nextInstalled.length; i++) {
        final ext = nextInstalled[i];
        if (ext.iconBytes != null && ext.iconBytes!.isNotEmpty) {
          _cachedIconBytesByPkg[ext.pkg] = ext.iconBytes!;
          continue;
        }
        final mem = _cachedIconBytesByPkg[ext.pkg];
        if (mem != null && mem.isNotEmpty) {
          nextInstalled[i] = ext.copyWith(iconBytes: mem);
          updated = true;
          continue;
        }
        final file = File(
          '${dir.path}${Platform.pathSeparator}${_sanitizeIconFilePrefix(ext.pkg)}_${ext.versionCode}.png',
        );
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            _cachedIconBytesByPkg[ext.pkg] = bytes;
            nextInstalled[i] = ext.copyWith(iconBytes: bytes);
            updated = true;
          }
        }
      }
      if (updated) {
        _installed = nextInstalled;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// Lazily ensures [pkg]'s extension icon is hydrated in memory (and cached on
  /// disk for future cold boots). Coalesces concurrent requests from multiple
  /// `SourceLogo` widgets into a single disk/native fetch.
  Future<void> ensureIconLoaded(String pkg) async {
    if (pkg.isEmpty) return;
    final mem = _cachedIconBytesByPkg[pkg];
    if (mem != null && mem.isNotEmpty) return;

    final match = _installed.where((e) => e.pkg == pkg).firstOrNull;
    if (match != null && match.iconBytes != null && match.iconBytes!.isNotEmpty) {
      _cachedIconBytesByPkg[pkg] = match.iconBytes!;
      return;
    }

    if (!_missingIconDiskLookups.contains(pkg)) {
      await _hydrateCachedIconsFromDisk();
      final afterDisk = _cachedIconBytesByPkg[pkg];
      if (afterDisk != null && afterDisk.isNotEmpty) return;
      _missingIconDiskLookups.add(pkg);
    }

    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return;
    if (_attemptedFullIconPkgs.contains(pkg)) return;
    _attemptedFullIconPkgs.add(pkg);

    // Fast path: extract only this single extension's icon straight to disk
    // without bulk-copying every installed APK's PNG across StandardMethodCodec.
    final dir = await _resolveIconCacheDir(create: true);
    if (dir != null && match != null) {
      final outPath =
          '${dir.path}${Platform.pathSeparator}${_sanitizeIconFilePrefix(pkg)}_${match.versionCode}.png';
      try {
        final extracted = await _channel
            .invokeMethod<bool>('extractExtensionIconToFile', {
          'pkg': pkg,
          'outPath': outPath,
        }).timeout(_timeoutFor('extractExtensionIconToFile'));
        if (extracted == true) {
          final file = File(outPath);
          if (await file.exists()) {
            final bytes = await file.readAsBytes();
            if (bytes.isNotEmpty) {
              _cachedIconBytesByPkg[pkg] = bytes;
              _missingIconDiskLookups.remove(pkg);
              final idx = _installed.indexWhere((e) => e.pkg == pkg);
              if (idx >= 0) {
                _installed[idx] = _installed[idx].copyWith(iconBytes: bytes);
                notifyListeners();
              }
              return;
            }
          }
        }
      } on MissingPluginException {
        // Test mocks / older hosts fall back to loadInstalled(includeIcons: true).
      } catch (_) {}
    }

    if (_inFlightFullIconLoad != null) {
      await _inFlightFullIconLoad;
      return;
    }
    final fut = loadInstalled(includeIcons: true).then<void>((_) {});
    _inFlightFullIconLoad = fut;
    try {
      await fut;
    } finally {
      if (identical(_inFlightFullIconLoad, fut)) {
        _inFlightFullIconLoad = null;
      }
    }
  }

  /// Repository signing fingerprints per extension package, learned from
  /// every repository index parsed by [fetchRepository].
  ///
  /// This is the Dart half of the install trust chain: [installFromUrl] hands
  /// a package's fingerprint to the native installer, which hard-blocks an
  /// APK whose signing certificate does not match (D2). Only the WINNING
  /// repository's fingerprint governs a package - the same precedence as the
  /// extension merge (the first configured repository wins).
  final Map<String, String> _signaturesByPkg = {};

  /// The learned pkg -> fingerprint map; exposed for contract tests.
  @visibleForTesting
  Map<String, String> get signaturesByPkg => Map.unmodifiable(_signaturesByPkg);

  /// Repository origin URL that installed each package (`pkg -> origin`).
  ///
  /// Prevents cross-repository update hijacking (Mihon v0.21.0 security model):
  /// once an extension is installed from a repository, only updates served from
  /// that same originating repository are offered.
  static const String _pinnedReposPrefKey = 'mihon_pinned_repos_v1';
  final Map<String, String> _pinnedReposByPkg = {};

  /// Normalizes a repo base URL or APK URL to a canonical origin+path prefix
  /// for repo-pinning comparisons (preserving non-default ports and only
  /// stripping known index/APK filenames rather than dotted directory names).
  static String? normalizeRepoOrigin(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return null;
    final canonical = normalizeRepoUrl(rawUrl) ?? rawUrl.trim();
    final uri = Uri.tryParse(canonical);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty) {
      final lastLower = segments.last.toLowerCase();
      if (lastLower.endsWith('.json') ||
          lastLower.endsWith('.pb') ||
          lastLower.endsWith('.apk')) {
        segments.removeLast();
      }
    }
    if (segments.isNotEmpty && segments.last.toLowerCase() == 'apk') {
      segments.removeLast();
    }
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final includePort = uri.hasPort &&
        !((scheme == 'https' && uri.port == 443) ||
            (scheme == 'http' && uri.port == 80));
    final portSuffix = includePort ? ':${uri.port}' : '';
    final basePath = segments.isEmpty ? '' : '/${segments.join('/')}';
    return '$scheme://$host$portSuffix$basePath';
  }

  /// Pinned repository origin URL for [pkg], if recorded.
  String? pinnedRepoOriginFor(String pkg) => _pinnedReposByPkg[pkg];

  /// Learned SHA-256 signing fingerprint for [pkg], if recorded.
  String? signatureFor(String pkg) => _signaturesByPkg[pkg];

  /// Snapshot of pinned repository origins (`pkg -> origin`) for backup export.
  Map<String, String> get pinnedReposByPkg => Map.unmodifiable(_pinnedReposByPkg);

  /// Snapshot of excluded global-search source IDs for backup export.
  Set<String> get excludedFromGlobalSearch =>
      Set.unmodifiable(_excludedFromGlobalSearch);

  /// Installed packages that were not found in any successfully fetched repo.
  final Set<String> _obsoletePackages = {};
  bool isObsolete(String pkg) => _obsoletePackages.contains(pkg);

  /// Service-owned active download/install tracking so progress survives
  /// screen navigation and supports per-package & batch cancellation.
  final Map<String, ({ValueNotifier<double> progress, CancelToken cancelToken})>
      _activeDownloads = {};

  /// Live download progress (0.0..1.0) for [pkg], or null if not downloading.
  ValueListenable<double>? downloadProgressFor(String pkg) =>
      _activeDownloads[pkg]?.progress;

  /// True while [pkg] is currently being downloaded or installed.
  bool isInstalling(String pkg) => _activeDownloads.containsKey(pkg);

  /// Cancels an active download for [pkg], if any.
  void cancelInstall(String pkg) {
    final active = _activeDownloads[pkg];
    if (active != null && !active.cancelToken.isCancelled) {
      active.cancelToken.cancel('Cancelled by user');
    }
  }

  /// Cancels every in-flight extension download.
  void cancelAllInstalls() {
    for (final active in _activeDownloads.values) {
      if (!active.cancelToken.isCancelled) {
        active.cancelToken.cancel('Cancelled by user');
      }
    }
  }

  /// Returns `true` when [pkg] has no pinned repo yet (pre-existing installs)
  /// or when [candidateApkOrRepoUrl] matches the package's pinned repository.
  bool isUpdateAllowedFromRepo(String pkg, String? candidateApkOrRepoUrl) {
    final pinned = _pinnedReposByPkg[pkg];
    if (pinned == null || pinned.isEmpty) return true;
    final candidateOrigin = normalizeRepoOrigin(candidateApkOrRepoUrl);
    if (candidateOrigin == null) return false;
    return candidateOrigin == pinned;
  }

  Future<void> _loadPinnedRepos() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_pinnedReposPrefKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _pinnedReposByPkg
          ..clear()
          ..addAll({
            for (final e in decoded.entries)
              if (e.key is String && e.value is String && (e.value as String).isNotEmpty)
                e.key as String: e.value as String,
          });
      }
    } catch (_) {}
  }

  Future<void> _persistPinnedRepos() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_pinnedReposPrefKey, jsonEncode(_pinnedReposByPkg));
    } catch (_) {}
  }

  List<MihonExtension> _installed = [];
  List<MihonExtension> get installed => List.unmodifiable(_installed);

  String? _lastUninstallError;

  /// Why the last [uninstall] failed, or null when it deleted the package.
  ///
  /// The card must stay visible after a failed deletion, so the screen has to
  /// be able to explain the failure without guessing.
  String? get lastUninstallError => _lastUninstallError;

  String? _lastInstallError;
  bool _lastInstallCancelled = false;

  /// Why the last [installFromFile] or [installFromUrl] failed, or null on success.
  String? get lastInstallError => _lastInstallError;

  /// True when the last [installFromUrl] was explicitly cancelled by the user.
  bool get lastInstallCancelled => _lastInstallCancelled;

  List<String> _repos = [];
  List<String> get repositories => List.unmodifiable(_repos);

  Set<String> _excludedFromGlobalSearch = {};
  bool _showNsfw = false;
  bool get showNsfw => _showNsfw;

  bool _globalIncognito = false;
  bool get globalIncognito => _globalIncognito;

  Set<String> _incognitoExtensions = {};
  Set<String> get incognitoExtensions => Set.unmodifiable(_incognitoExtensions);

  Set<String> _disabledSources = {};
  Set<String> get disabledSources => Set.unmodifiable(_disabledSources);

  /// User-selected extension languages (lowercase codes like `en`, `id`).
  /// Empty means all languages are enabled.
  Set<String> _enabledLanguages = {};
  bool _multiLanguageEnabled = true;
  Set<String> get enabledLanguages => Set.unmodifiable(_enabledLanguages);
  bool get multiLanguageEnabled => _multiLanguageEnabled;
  bool get hasActiveLanguageFilter =>
      _enabledLanguages.isNotEmpty || !_multiLanguageEnabled;

  bool _initialized = false;
  bool get isInitialized => _initialized;
  Future<void>? _initFuture;

  /// Loads persisted extension settings and the installed-package cache.
  ///
  /// SINGLE-FLIGHT & RETRYABLE: concurrent callers share the same in-flight
  /// future, and `_initialized` is latched only on SUCCESS. A failed attempt
  /// is logged and swallowed, clearing `_initFuture` so the next call retries.
  Future<void> initialize() {
    if (_initialized) return Future<void>.value();
    return _initFuture ??= _doInitialize().whenComplete(() {
      _initFuture = null;
    });
  }

  Future<void> _doInitialize() async {
    try {
      final snapFuture = _prefs.load();
      await Future.wait<void>([
        snapFuture,
        _memoStore.load(),
        _loadPinnedRepos(),
      ]);
      final snap = await snapFuture;
      if (snap.repos != null) {
        final merged = List<String>.of(snap.repos!);
        for (final repo in _repos) {
          final norm = normalizeRepoUrl(repo);
          if (norm == null) continue;
          if (!merged.any((existing) => normalizeRepoUrl(existing) == norm)) {
            merged.add(repo);
          }
        }
        _repos = merged;
      }
      _excludedFromGlobalSearch = snap.excludedFromGlobalSearch;
      _showNsfw = snap.showNsfw;
      _globalIncognito = snap.globalIncognito;
      _incognitoExtensions = snap.incognitoExtensions;
      _disabledSources = snap.disabledSources;
      _enabledLanguages = snap.enabledLanguages;
      _multiLanguageEnabled = snap.multiLanguageEnabled;
      _repoSourcesByPkg.addAll(snap.repoSourcesByPkg);
      _repoNamesByPkg.addAll(snap.repoNamesByPkg);
      for (final sources in _repoSourcesByPkg.values) {
        _rememberSourceNames(sources);
      }
      _signaturesByPkg.addAll(snap.signaturesByPkg);
      _repoMetadataByUrl.addAll(snap.repoMetadataByUrl);
      // Keep cold boot fast by skipping APK/PNG decoding up front, then
      // hydrate previously cached source logos from disk asynchronously.
      await loadInstalled(includeIcons: false);
      unawaited(_hydrateCachedIconsFromDisk());
      if (_installed.any((e) => e.sources.isEmpty)) {
        unawaited(_backgroundBackfillFromRepo());
      }
      _initialized = true;
      notifyListeners();
    } catch (e) {
      // No latch on failure: the next initialize() call retries.
      debugPrint('MihonExtensionService init error: $e');
    }
  }

  void _rememberSourceNames(Iterable<MihonSourceInfo> sources) {
    for (final s in sources) {
      final name = s.name.trim();
      if (s.id.isNotEmpty && name.isNotEmpty) {
        _historicalSourceNames[s.id] = name;
      }
    }
  }

  // ------------------------------------------------------------- Settings

  Future<void> setGlobalIncognito(bool value) async {
    _globalIncognito = value;
    await _prefs.setGlobalIncognito(value);
    notifyListeners();
  }

  Future<void> setExtensionIncognito(String pkg, bool enabled) async {
    if (enabled) {
      _incognitoExtensions.add(pkg);
    } else {
      _incognitoExtensions.remove(pkg);
    }
    await _prefs.setIncognitoExtensions(_incognitoExtensions);
    notifyListeners();
  }

  bool isExtensionIncognito(String pkg) => _incognitoExtensions.contains(pkg);

  bool isSourceEnabled(String sourceId) {
    final cleanId = sourceId.startsWith('mihon_') ? sourceId.substring(6) : sourceId;
    return !_disabledSources.contains(cleanId);
  }

  Future<void> setSourceEnabled(String sourceId, bool enabled) async {
    final cleanId = sourceId.startsWith('mihon_') ? sourceId.substring(6) : sourceId;
    if (enabled) {
      _disabledSources.remove(cleanId);
    } else {
      _disabledSources.add(cleanId);
    }
    await _prefs.setDisabledSources(_disabledSources);
    notifyListeners();
  }

  /// Whether a community source with language code [lang] passes the user's
  /// enabled-languages filter.
  ///
  /// When [enabledLanguages] is empty, every specific language is allowed.
  /// `all` and `multi` are governed by [multiLanguageEnabled] (default `true`)
  /// so users can toggle Multi-language extensions on or off independently.
  bool isLanguageEnabled(String lang) {
    final clean = lang.trim().toLowerCase();
    if (clean.isEmpty) return true;
    if (clean == 'all' || clean == 'multi') return _multiLanguageEnabled;
    if (_enabledLanguages.isEmpty) return true;
    return _enabledLanguages.contains(clean);
  }

  /// Whether [ext] (either its package language or any of its declared sources)
  /// passes the active enabled-languages filter.
  bool isExtensionLanguageEnabled(MihonExtension ext) {
    if (!hasActiveLanguageFilter) return true;
    if (isLanguageEnabled(ext.lang)) return true;
    if (ext.sources.isNotEmpty) {
      return ext.sources.any((s) => isLanguageEnabled(s.lang));
    }
    return false;
  }

  /// Persists the enabled language codes (empty set = all languages) and
  /// notifies listeners so `CatalogProvider` re-syncs registered sources.
  Future<void> setEnabledLanguages(Set<String> languages) async {
    _enabledLanguages = languages
        .map((l) => l.trim().toLowerCase())
        .where((l) => l.isNotEmpty)
        .toSet();
    await _prefs.setEnabledLanguages(_enabledLanguages);
    notifyListeners();
  }

  /// Persists whether multi-language (`all` / `multi`) extensions and sources
  /// are shown, and notifies listeners immediately.
  Future<void> setMultiLanguageEnabled(bool enabled) async {
    if (_multiLanguageEnabled == enabled) return;
    _multiLanguageEnabled = enabled;
    await _prefs.setMultiLanguageEnabled(enabled);
    notifyListeners();
  }

  /// Distinct non-meta language codes present across installed extensions,
  /// sorted with `en` first.
  List<String> installedLanguageCodes() {
    final codes = <String>{};
    for (final ext in _installed) {
      for (final s in ext.sources) {
        final code = s.lang.trim().toLowerCase();
        if (code.isNotEmpty && code != 'all' && code != 'multi') {
          codes.add(code);
        }
      }
    }
    final list = codes.toList()
      ..sort((a, b) {
        if (a == 'en') return -1;
        if (b == 'en') return 1;
        return a.compareTo(b);
      });
    return list;
  }

  String? getPackageForSourceId(String sourceId) {
    final cleanId = sourceId.startsWith('mihon_') ? sourceId.substring(6) : sourceId;
    for (final ext in _installed) {
      for (final s in ext.sources) {
        if (s.id == cleanId) return ext.pkg;
      }
    }
    return null;
  }

  /// Human-readable name of a community source id (`mihon_<id>` or the raw
  /// numeric id).
  ///
  /// Bookmarks only persist the source id, so screens that group by source
  /// would otherwise show `mihon_8123456`. Installed extensions win; the
  /// persisted repo-by-package cache is the fallback so a source whose
  /// extension was uninstalled still has a name. Returns null when neither
  /// knows the id, letting callers use a generic label rather than the raw
  /// numeric id.
  String? sourceNameForId(String sourceId) {
    final cleanId = sourceId.startsWith('mihon_') ? sourceId.substring(6) : sourceId;
    if (cleanId.isEmpty) return null;
    for (final ext in _installed) {
      for (final s in ext.sources) {
        if (s.id == cleanId && s.name.trim().isNotEmpty) return s.name.trim();
      }
    }
    for (final sources in _repoSourcesByPkg.values) {
      for (final s in sources) {
        if (s.id == cleanId && s.name.trim().isNotEmpty) return s.name.trim();
      }
    }
    return _historicalSourceNames[cleanId];
  }

  bool isIncognitoActive({String? pkg, String? sourceId}) {
    if (_globalIncognito) return true;
    if (pkg != null && _incognitoExtensions.contains(pkg)) return true;
    if (sourceId != null) {
      final foundPkg = getPackageForSourceId(sourceId);
      if (foundPkg != null && _incognitoExtensions.contains(foundPkg)) {
        return true;
      }
    }
    return false;
  }

  Future<void> setShowNsfw(bool value) async {
    _showNsfw = value;
    await _prefs.setShowNsfw(value);
    notifyListeners();
  }

  /// Adds [url] to the configured repositories.
  ///
  /// Returns false when [url] is not an absolute http(s) address, or when the
  /// same repository is already configured. Validation lives here rather than
  /// in the callers so the manual entry field in `ExtensionsScreen` and the
  /// `tachiyomi://add-repo` deep link accept exactly the same URLs - the
  /// convenient path must not be stricter than the typed one.
  /// Cached display metadata (`repo.json` / index name) for a configured
  /// repository URL, or `null` when not yet resolved.
  MihonRepoMetadata? repoMetadataFor(String url) {
    final normalized = normalizeRepoUrl(url) ?? url.trim();
    return _repoMetadataByUrl[normalized] ?? _repoMetadataByUrl[url.trim()];
  }

  /// Display name for a configured repository URL: prefers the repository's
  /// actual `name` / `shortName` from `repo.json` or its index, falling back
  /// to the URL host until metadata is fetched.
  String repoDisplayName(String url) {
    final name = repoMetadataFor(url)?.displayName;
    if (name != null && name.isNotEmpty) return name;
    final host = Uri.tryParse(url.trim())?.host;
    return host == null || host.isEmpty ? url : host;
  }

  /// Resolved logo/avatar URL for a configured repository URL (explicit
  /// `repo.json` icon, GitHub owner avatar, or origin favicon), or `null`.
  String? repoIconUrl(String url) =>
      MihonRepoMetadata.resolveIconUrl(url, meta: repoMetadataFor(url));

  /// Records display metadata for [url] (used by repo fetches and tests).
  @visibleForTesting
  void cacheRepoMetadata(String url, MihonRepoMetadata meta) {
    if (meta.isEmpty) return;
    final key = normalizeRepoUrl(url) ?? url.trim();
    final existing = _repoMetadataByUrl[key];
    _repoMetadataByUrl[key] =
        existing != null ? existing.mergeWith(meta) : meta;
    unawaited(_prefs.setRepoMetadata(_repoMetadataByUrl));
    notifyListeners();
  }

  /// Best-effort background fetch of `repo.json` metadata for any configured
  /// repository that does not yet have a cached display name.
  Future<void> refreshMissingRepoMetadata() async {
    if (!_hasCustomDio && Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final pending = <String>[
      for (final url in _repos)
        if (repoMetadataFor(url)?.displayName == null) url,
    ];
    if (pending.isEmpty) return;
    await Future.wait([
      for (final url in pending) _fetchAndCacheRepoMetadata(url),
    ]);
  }

  Future<void> _fetchAndCacheRepoMetadata(String url) async {
    if (!_hasCustomDio && Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final key = normalizeRepoUrl(url) ?? url.trim();
    if (!_repoMetadataInFlight.add(key)) return;
    try {
      final meta = await _repoClient.fetchRepoMetadata(key);
      if (meta == null || meta.isEmpty) return;
      final existing = _repoMetadataByUrl[key];
      _repoMetadataByUrl[key] =
          existing != null ? existing.mergeWith(meta) : meta;
      await _prefs.setRepoMetadata(_repoMetadataByUrl);
      notifyListeners();
    } catch (_) {
      // Optional enrichment; never fails repository management.
    } finally {
      _repoMetadataInFlight.remove(key);
    }
  }

  /// Reloads the repository URL list from SharedPreferences (e.g. after a
  /// backup restore writes merged URLs directly to disk).
  Future<void> reloadRepositories() async {
    final snap = await _prefs.load();
    _repos = (snap.repos ?? const <String>[])
        .map(normalizeRepoUrl)
        .whereType<String>()
        .toSet()
        .toList();
    notifyListeners();
  }

  Future<bool> addRepository(String url) async {
    final normalized = normalizeRepoUrl(url);
    if (normalized == null) return false;
    if (_repos.any((repo) => normalizeRepoUrl(repo) == normalized)) {
      return false;
    }
    _repos.add(normalized);
    await _prefs.setRepositories(_repos);
    notifyListeners();
    unawaited(_fetchAndCacheRepoMetadata(normalized));
    return true;
  }

  Future<void> removeRepository(String url) async {
    final normalized = normalizeRepoUrl(url);
    final removedOrigin = normalizeRepoOrigin(normalized ?? url);
    _repos.removeWhere(
      (r) => r == url || (normalized != null && normalizeRepoUrl(r) == normalized),
    );
    _repoClient.clearCache(url);
    var metaRemoved = _repoMetadataByUrl.remove(url) != null;
    if (normalized != null) {
      metaRemoved = (_repoMetadataByUrl.remove(normalized) != null) || metaRemoved;
    }
    if (removedOrigin != null) {
      for (var i = 0; i < _installed.length; i++) {
        final ext = _installed[i];
        if (ext.hasUpdate && normalizeRepoOrigin(ext.apk) == removedOrigin) {
          _installed[i] = ext.copyWith(hasUpdate: false);
        }
      }
    }
    await _prefs.setRepositories(_repos);
    if (metaRemoved) {
      unawaited(_prefs.setRepoMetadata(_repoMetadataByUrl));
    }
    notifyListeners();
  }

  /// Reorders configured repositories (earlier entries win duplicate packages).
  Future<void> reorderRepositories(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _repos.length) return;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    if (target < 0 || target >= _repos.length || target == oldIndex) return;
    final item = _repos.removeAt(oldIndex);
    _repos.insert(target, item);
    await _prefs.setRepositories(_repos);
    notifyListeners();
  }

  bool isIncludedInGlobalSearch(String sourceId) {
    final cleanId = sourceId.startsWith('mihon_') ? sourceId.substring(6) : sourceId;
    return !_excludedFromGlobalSearch.contains(cleanId) &&
        !_excludedFromGlobalSearch.contains('mihon_$cleanId');
  }

  Future<void> setIncludedInGlobalSearch(String sourceId, bool included) async {
    final cleanId = sourceId.startsWith('mihon_') ? sourceId.substring(6) : sourceId;
    if (included) {
      _excludedFromGlobalSearch.remove(cleanId);
      _excludedFromGlobalSearch.remove('mihon_$cleanId');
    } else {
      _excludedFromGlobalSearch.add(cleanId);
    }
    await _prefs.setExcludedFromGlobalSearch(_excludedFromGlobalSearch);
    notifyListeners();
  }

  /// Whether every source of [extension] participates in All-sources search.
  ///
  /// Extensions do not carry a single search toggle: the persisted unit is the
  /// source id, so the extension-level switch reads as "included" only when
  /// none of its sources is excluded.
  bool isExtensionIncludedInGlobalSearch(MihonExtension extension) {
    if (extension.sources.isEmpty) return true;
    return extension.sources.every((s) => isIncludedInGlobalSearch(s.id));
  }

  /// Includes or excludes every source of [extension] from All-sources
  /// search. Scoped searches (a single source chip) are unaffected: this only
  /// hides the extension's rail when the search runs across `All`.
  Future<void> setExtensionIncludedInGlobalSearch(
    MihonExtension extension,
    bool included,
  ) async {
    for (final source in extension.sources) {
      final cleanId =
          source.id.startsWith('mihon_') ? source.id.substring(6) : source.id;
      if (included) {
        _excludedFromGlobalSearch.remove(cleanId);
        _excludedFromGlobalSearch.remove('mihon_$cleanId');
      } else {
        _excludedFromGlobalSearch.add(cleanId);
      }
    }
    await _prefs.setExcludedFromGlobalSearch(_excludedFromGlobalSearch);
    notifyListeners();
  }

  // -------------------------------------------------- Installed Management

  /// Human-readable provider attribution for [ext] (e.g. `'Keiyoushi'`).
  String repoLabelForExtension(MihonExtension ext) {
    final direct = ext.repoName?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    final cached = _repoNamesByPkg[ext.pkg]?.trim();
    if (cached != null && cached.isNotEmpty) return cached;
    final pinned = _repoNameForPinnedOrigin(ext.pkg);
    if (pinned != null && pinned.isNotEmpty) return pinned;
    return ext.repoLabel;
  }

  String? _repoNameForPinnedOrigin(String pkg) {
    final pinned = _pinnedReposByPkg[pkg];
    if (pinned == null || pinned.isEmpty) return null;
    return _repoNameForOrigin(pinned) ??
        MihonRepoMetadata.deriveProviderNameFromUrl(pinned);
  }

  String? _repoNameForOrigin(String origin) {
    for (final entry in _repoMetadataByUrl.entries) {
      if (normalizeRepoOrigin(entry.key) == origin) {
        final name = entry.value.providerName;
        if (name != null && name.isNotEmpty) return name;
      }
    }
    return null;
  }

  Future<List<MihonExtension>> loadInstalled({bool includeIcons = true}) async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) {
      return _installed; // Mock/noop on non-Android dev environments
    }
    try {
      final result = await _channel
          .invokeMethod<List<dynamic>>(
            'listExtensions',
            {'includeIcons': includeIcons},
          )
          .timeout(_timeoutFor('listExtensions'));
      if (result != null) {
        final existingIcons = includeIcons
            ? const <String, Uint8List>{}
            : {
                ..._cachedIconBytesByPkg,
                for (final e in _installed)
                  if (e.iconBytes != null) e.pkg: e.iconBytes!,
              };
        final existingRepoNames = <String, String>{
          ..._repoNamesByPkg,
          for (final e in _installed)
            if (e.repoName != null && e.repoName!.trim().isNotEmpty)
              e.pkg: e.repoName!,
        };
        final existingUpdates = <String, ({int versionCode, String apk})>{
          for (final e in _installed)
            if (e.hasUpdate && e.apk != null)
              e.pkg: (versionCode: e.versionCode, apk: e.apk!),
        };
        final merged = mergeInstalledExtensions(result, _repoSourcesByPkg);
        _installed = [
          for (final ext in merged.extensions)
            () {
              final pending = existingUpdates[ext.pkg];
              final keepUpdate =
                  pending != null && pending.versionCode == ext.versionCode;
              return ext.copyWith(
                iconBytes: ext.iconBytes ?? existingIcons[ext.pkg],
                repoName: ext.repoName ??
                    existingRepoNames[ext.pkg] ??
                    _repoNameForPinnedOrigin(ext.pkg),
                hasUpdate: keepUpdate ? true : ext.hasUpdate,
                apk: keepUpdate ? pending.apk : ext.apk,
              );
            }(),
        ];
        for (final ext in _installed) {
          _rememberSourceNames(ext.sources);
          if (includeIcons && ext.iconBytes != null && ext.iconBytes!.isNotEmpty) {
            unawaited(_persistIconBytes(ext.pkg, ext.versionCode, ext.iconBytes!));
          }
        }
        if (merged.discoveredSources) {
          _persistSourcesCache();
        }
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Error listing installed extensions: $e');
    }
    return _installed;
  }

  /// Installs an APK from a local file path.
  ///
  /// [expectedPkg] / [expectedSignature] carry the install trust chain (D2
  /// hard block): the native installer refuses an APK whose manifest package
  /// differs from [expectedPkg] or whose signing certificate does not match
  /// [expectedSignature] (the repository's fingerprint). A local file-picker
  /// install passes NEITHER - no repository vouches for it, and the native
  /// side treats null as "skip that check" so the local-install feature is
  /// preserved.
  bool _batchReloadDeferred = false;
  bool _batchNeedsReload = false;

  /// Runs a batch of installs (e.g. "Update all") with `loadInstalled()`
  /// deferred until the entire batch completes, avoiding O(N²) icon & APK scans.
  Future<T> runBatchInstall<T>(Future<T> Function() action) async {
    _batchReloadDeferred = true;
    _batchNeedsReload = false;
    try {
      return await action();
    } finally {
      _batchReloadDeferred = false;
      if (_batchNeedsReload) {
        _batchNeedsReload = false;
        await loadInstalled();
      }
    }
  }

  Future<bool> installFromFile(
    String filePath, {
    String? expectedPkg,
    String? expectedSignature,
  }) async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return false;
    _lastInstallError = null;
    _lastInstallCancelled = false;
    try {
      final success = await _channel
          .invokeMethod<bool>('installExtension', {
        'path': filePath,
        'expectedPkg': ?expectedPkg,
        'expectedSignature': ?expectedSignature,
      }).timeout(_timeoutFor('installExtension'));
      if (success == true) {
        if (_batchReloadDeferred) {
          _batchNeedsReload = true;
        } else {
          await loadInstalled();
        }
        return true;
      }
      _lastInstallError = 'Extension host rejected the APK';
    } catch (e) {
      // A native refusal (signature mismatch, package mismatch, downgrade)
      // crosses as a PlatformException whose message names the exact reason.
      _lastInstallError = describeFailure(e);
      debugPrint('Error installing extension from $filePath: $_lastInstallError');
    }
    return false;
  }

  /// Below this size a downloaded extension APK is a 404/HTML error page or an
  /// empty stub, never a real package (real extension repo APKs are 50 KB - 2 MB).
  /// Checked two ways: against the response's declared content length
  /// (aborting before the rest of the body is written) and against the file
  /// size on disk after the download.
  static const int _minApkDownloadBytes = 10 * 1024;

  /// The documented download floor, for contract tests.
  @visibleForTesting
  static int get minApkDownloadBytes => _minApkDownloadBytes;

  static final Random _tempNameRandom = Random();

  /// Unique per-call temp download target for [pkgName] (sanitized so `/` or
  /// `..` in an untrusted index can never escape the temp directory).
  @visibleForTesting
  static String tempApkFileName(String pkgName, {int? micros, int? random}) {
    final safePkg = _sanitizeIconFilePrefix(pkgName);
    final stamp = micros ?? DateTime.now().microsecondsSinceEpoch;
    final suffix =
        (random ?? _tempNameRandom.nextInt(0x10000)).toRadixString(16).padLeft(4, '0');
    return 'temp_${safePkg}_${stamp}_$suffix.apk';
  }

  /// Downloads an extension APK and installs it with the repository trust
  /// chain, returning a typed per-call outcome (safe under concurrent batches).
  Future<({bool ok, String? error, bool cancelled})> installFromUrlDetailed(
    String apkFilename,
    String pkgName, {
    String? baseUrl,
    void Function(double progress)? onProgress,
    bool reloadInstalled = true,
  }) async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) {
      return (ok: false, error: 'Android host required', cancelled: false);
    }
    if (_activeDownloads.containsKey(pkgName)) {
      return (
        ok: false,
        error: 'Download already in progress',
        cancelled: false,
      );
    }
    _lastInstallError = null;
    _lastInstallCancelled = false;

    final bool isAbsoluteUrl = apkFilename.startsWith('http://') ||
        apkFilename.startsWith('https://');
    final String downloadUrl;
    if (isAbsoluteUrl) {
      downloadUrl = apkFilename;
    } else if (baseUrl != null && baseUrl.isNotEmpty) {
      downloadUrl = baseUrl + apkFilename;
    } else {
      const msg = 'Extension has no downloadable APK URL';
      _lastInstallError = msg;
      debugPrint(
        'Extension $pkgName has no downloadable APK URL (relative apk name '
        '"$apkFilename" without an explicit base url); refusing to install',
      );
      return (ok: false, error: msg, cancelled: false);
    }

    final progressNotifier = ValueNotifier<double>(0.0);
    final cancelToken = CancelToken();
    _activeDownloads[pkgName] = (
      progress: progressNotifier,
      cancelToken: cancelToken,
    );
    notifyListeners();

    File? tempFile;
    var lastProgressReportMs = 0;
    try {
      final tempDir = await getTemporaryDirectory();
      tempFile = File('${tempDir.path}/${tempApkFileName(pkgName)}');

      await _dio.download(
        downloadUrl,
        tempFile.path,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          if (total > 0 &&
              total < _minApkDownloadBytes &&
              !cancelToken.isCancelled) {
            cancelToken.cancel(
              'APK content length $total is below the '
              '$_minApkDownloadBytes-byte floor',
            );
          }
          if (total > 0) {
            final ratio = (received / total).clamp(0.0, 1.0);
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            if (ratio >= 1.0 ||
                (nowMs - lastProgressReportMs) >= 60 ||
                (ratio - progressNotifier.value).abs() >= 0.03) {
              lastProgressReportMs = nowMs;
              progressNotifier.value = ratio;
              onProgress?.call(ratio);
            }
          }
        },
      );

      final downloadedBytes =
          await tempFile.exists() ? await tempFile.length() : 0;
      if (downloadedBytes < _minApkDownloadBytes) {
        final msg = 'Downloaded APK was incomplete ($downloadedBytes bytes)';
        _lastInstallError = msg;
        debugPrint(
          'Downloaded extension APK for $pkgName is only $downloadedBytes bytes '
          '(floor $_minApkDownloadBytes); treating the download as failed',
        );
        return (ok: false, error: msg, cancelled: false);
      }

      progressNotifier.value = 1.0;
      final installed = await installFromFile(
        tempFile.path,
        expectedPkg: pkgName,
        expectedSignature: _signaturesByPkg[pkgName],
      );
      if (installed) {
        final origin = normalizeRepoOrigin(baseUrl ?? downloadUrl);
        if (origin != null) {
          _pinnedReposByPkg[pkgName] = origin;
          unawaited(_persistPinnedRepos());
          final providerName = _repoNameForOrigin(origin) ??
              MihonRepoMetadata.deriveProviderNameFromUrl(
                baseUrl ?? downloadUrl,
              );
          if (providerName != null && providerName.isNotEmpty) {
            _repoNamesByPkg[pkgName] = providerName;
            final idx = _installed.indexWhere((e) => e.pkg == pkgName);
            if (idx >= 0 &&
                (_installed[idx].repoName == null ||
                    _installed[idx].repoName!.trim().isEmpty)) {
              _installed[idx] = _installed[idx].copyWith(repoName: providerName);
              notifyListeners();
            }
            _persistSourcesCache();
          }
        }
        if (pendingUpdateCount == 0) {
          unawaited(_notificationService.cancelExtensionUpdates());
        }
        return (ok: true, error: null, cancelled: false);
      }
      final err = _lastInstallError ?? 'Extension host rejected the APK';
      return (ok: false, error: err, cancelled: false);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) {
        final reason = e.error?.toString() ?? '';
        final userCancel = reason == 'Cancelled by user';
        final msg = userCancel ? 'Cancelled' : describeFailure(e);
        if (!userCancel) {
          _lastInstallError = msg;
        } else {
          _lastInstallCancelled = true;
        }
        return (ok: false, error: msg, cancelled: userCancel);
      }
      final msg = describeFailure(e);
      _lastInstallError = msg;
      debugPrint('Error downloading extension APK: $e');
      return (ok: false, error: msg, cancelled: false);
    } catch (e) {
      final msg = describeFailure(e);
      _lastInstallError = msg;
      debugPrint('Error downloading extension APK: $e');
      return (ok: false, error: msg, cancelled: false);
    } finally {
      _activeDownloads.remove(pkgName);
      progressNotifier.dispose();
      notifyListeners();
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
        } catch (e) {
          debugPrint('Could not delete temp extension APK ${tempFile.path}: $e');
        }
      }
    }
  }

  /// Downloads an extension APK and installs it with the repository trust
  /// chain.
  Future<bool> installFromUrl(
    String apkFilename,
    String pkgName, {
    String? baseUrl,
    void Function(double progress)? onProgress,
  }) async {
    final result = await installFromUrlDetailed(
      apkFilename,
      pkgName,
      baseUrl: baseUrl,
      onProgress: onProgress,
    );
    return result.ok;
  }

  /// Deletes an installed extension package.
  ///
  /// Local state is mutated ONLY after the native host confirms the deletion.
  /// The previous version cleared the card first and returned `success ?? true`
  /// on a null reply, so a failed (or unanswered) deletion still removed the
  /// extension from the UI while its APK stayed on disk.
  Future<bool> uninstall(String pkgName) async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return false;

    final bool deleted;
    try {
      deleted = await _channel
              .invokeMethod<bool>('uninstallExtension', {'pkg': pkgName})
              .timeout(_timeoutFor('uninstallExtension')) ??
          false;
    } catch (e, stack) {
      _lastUninstallError = 'Could not uninstall $pkgName: ${describeFailure(e)}';
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'uninstall($pkgName)',
      );
      notifyListeners();
      return false;
    }

    if (!deleted) {
      _lastUninstallError =
          'The extension host could not delete $pkgName. Reopen Koma and try again.';
      notifyListeners();
      return false;
    }

    if (_pinnedReposByPkg.remove(pkgName) != null) {
      unawaited(_persistPinnedRepos());
    }

    _lastUninstallError = null;
    final removedSources = _repoSourcesByPkg.remove(pkgName);
    if (removedSources != null) {
      _rememberSourceNames(removedSources);
    }
    for (final ext in _installed) {
      if (ext.pkg == pkgName) _rememberSourceNames(ext.sources);
    }
    _signaturesByPkg.remove(pkgName);
    _repoNamesByPkg.remove(pkgName);
    unawaited(_deleteCachedIconsForPkg(pkgName));
    _filtersCache.clear();
    // Drop it before the listing so the card disappears even if the follow-up
    // listing fails; [loadInstalled] then reconciles with the host.
    _installed.removeWhere((e) => e.pkg == pkgName);
    await loadInstalled();
    _installed.removeWhere((e) => e.pkg == pkgName);
    _persistSourcesCache();
    if (pendingUpdateCount == 0) {
      unawaited(_notificationService.cancelExtensionUpdates());
    }
    notifyListeners();
    return true;
  }

  Future<void> flushCookies() async {
    if (!kIsWeb && (Platform.isAndroid || debugMockAndroid)) {
      try {
        await _channel
            .invokeMethod<bool>('flushCookies')
            .timeout(_timeoutFor('flushCookies'));
      } catch (e) {
        debugPrint('Error flushing cookies: $e');
      }
    }
  }

  /// Clears cookies, cached Cloudflare clearances, and failure memos for [urls].
  Future<bool> clearCookies(List<String> urls) async {
    if (urls.isEmpty) return true;
    if (kIsWeb || (!Platform.isAndroid && !debugMockAndroid)) return false;
    try {
      final ok = await _channel
          .invokeMethod<bool>('clearCookies', {'urls': urls})
          .timeout(_timeoutFor('clearCookies'));
      return ok == true;
    } catch (e) {
      debugPrint('Error clearing cookies: $e');
      return false;
    }
  }

  /// Reads preference definitions for a `ConfigurableSource`, returning both
  /// the parsed items and any load error so the UI can offer a Retry state.
  Future<({List<Map<String, dynamic>> items, String? error})>
      getSourcePreferencesDetailed(String sourceId) async {
    if (kIsWeb || (!Platform.isAndroid && !debugMockAndroid)) {
      return (items: const <Map<String, dynamic>>[], error: null);
    }
    try {
      final result = await _channel
          .invokeMethod<List<dynamic>>(
              'getSourcePreferences', {'sourceId': sourceId})
          .timeout(_timeoutFor('getSourcePreferences'));
      if (result == null) {
        return (items: const <Map<String, dynamic>>[], error: null);
      }
      return (
        items: result
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList(),
        error: null,
      );
    } catch (e) {
      debugPrint('Error reading source preferences for $sourceId: $e');
      return (
        items: const <Map<String, dynamic>>[],
        error: describeFailure(e),
      );
    }
  }

  /// Reads preference definitions for a `ConfigurableSource`.
  Future<List<Map<String, dynamic>>> getSourcePreferences(String sourceId) async {
    final res = await getSourcePreferencesDetailed(sourceId);
    return res.items;
  }

  /// Updates a single preference value for a `ConfigurableSource` and
  /// invalidates cached page lists for that source.
  Future<bool> setSourcePreference(
    String sourceId,
    String key,
    dynamic value,
  ) async {
    if (kIsWeb || (!Platform.isAndroid && !debugMockAndroid)) return false;
    try {
      final ok = await _channel
          .invokeMethod<bool>('setSourcePreference', {
        'sourceId': sourceId,
        'key': key,
        'value': value,
      }).timeout(_timeoutFor('setSourcePreference'));
      if (ok == true) {
        unawaited(MihonPageListCache.instance.invalidateSource(sourceId));
      }
      return ok == true;
    } catch (e) {
      debugPrint('Error saving source preference $key for $sourceId: $e');
      return false;
    }
  }

  /// Triggers an `onPreferenceClickListener` on a clickable `Preference`.
  Future<bool> clickSourcePreference(String sourceId, String key) async {
    if (kIsWeb || (!Platform.isAndroid && !debugMockAndroid)) return false;
    try {
      final ok = await _channel
          .invokeMethod<bool>('clickSourcePreference', {
        'sourceId': sourceId,
        'key': key,
      }).timeout(_timeoutFor('clickSourcePreference'));
      return ok == true;
    } catch (e) {
      debugPrint('Error clicking source preference $key for $sourceId: $e');
      return false;
    }
  }

  /// Runs the native hidden-WebView Cloudflare verifier for [url].
  ///
  /// Returns the solver's own verdict (`solved` / `reason` / `interactive`)
  /// rather than throwing: a challenge that cannot be cleared headlessly is an
  /// expected outcome, with the visible WebView as the fallback. Non-Android
  /// platforms report `solved: false` so callers degrade to their normal error
  /// path.
  ///
  /// [sourceId] lets the native host read the extension's OWN User-Agent when
  /// [userAgent] is omitted. A clearance is bound to the UA that minted it, so
  /// solving with a different UA would leave the retried request challenged
  /// again. [method] and [headers] mirror the challenged request: the solver
  /// loads the site root for non-GET requests and forwards the safe headers.
  Future<({bool solved, String reason, bool interactive})> solveCloudflare(
    String url, {
    String? userAgent,
    String? sourceId,
    String? method,
    Map<String, String>? headers,
  }) async {
    if (kIsWeb || (!Platform.isAndroid && !debugMockAndroid)) {
      return (
        solved: false,
        reason: 'Cloudflare solve requires Android',
        interactive: false,
      );
    }
    try {
      final reply = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'solveCloudflare',
        {
          'url': url,
          'userAgent': userAgent,
          'sourceId': ?sourceId,
          'method': ?method,
          if (headers != null && headers.isNotEmpty) 'headers': headers,
        },
      ).timeout(_timeoutFor('solveCloudflare'));
      if (reply == null) {
        return (solved: false, reason: 'no solver reply', interactive: false);
      }
      return (
        solved: reply['solved'] == true,
        reason: (reply['reason'] as String?) ?? 'unknown',
        interactive: reply['interactive'] == true,
      );
    } catch (e) {
      debugPrint('Cloudflare solve failed: $e');
      return (solved: false, reason: e.toString(), interactive: false);
    }
  }

  /// Records a clearance the user earned in the visible WebView, so later
  /// OkHttp requests and Dart image loads replay the UA the cookie is bound to.
  ///
  /// [previousClearance] is the `cf_clearance` value read before the WebView
  /// opened. When the value did not change the user merely looked at the page
  /// and nothing is recorded. Returns true when a new clearance was found.
  Future<bool> finalizeWebViewSolve(
    String url, {
    String? previousClearance,
    String? userAgent,
  }) async {
    if (kIsWeb || (!Platform.isAndroid && !debugMockAndroid)) return false;
    try {
      final reply = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'finalizeWebViewSolve',
        {
          'url': url,
          'previousClearance': previousClearance,
          'userAgent': userAgent,
        },
      ).timeout(_timeoutFor('finalizeWebViewSolve'));
      return reply?['solved'] == true;
    } catch (e) {
      debugPrint('Cloudflare finalize failed: $e');
      return false;
    }
  }

  /// Reads the cookie header the native store holds for [url], for Dart-side
  /// scrapers that must replay `cf_clearance` on their retried request.
  Future<String> getCookieHeader(String url) async {
    if (kIsWeb || (!Platform.isAndroid && !debugMockAndroid)) return '';
    try {
      final header = await _channel.invokeMethod<String>(
        'getCookieHeader',
        {'url': url},
      ).timeout(_timeoutFor('getCookieHeader'));
      return header ?? '';
    } catch (e) {
      debugPrint('Cookie header read failed: $e');
      return '';
    }
  }

  // ---------------------------------------------------- Repository Discovery

  /// Reads every user-configured repository and merges them by package.
  ///
  /// Each repository is read independently and a failure is recorded in
  /// [MihonRepositoryFetch.errors] instead of aborting the rest.
  ///
  /// When a package exists in more than one repository the extension repo
  /// repository wins: it is always read first, so its metadata is the one
  /// kept.
  Future<MihonRepositoryFetch> fetchRepository({String? repoUrl}) =>
      _fetchRepository(repoUrl: repoUrl);

  /// Clears cached repository indexes so the next [fetchRepository] hits the
  /// network with conditional `If-None-Match` (ETag) validation.
  void invalidateRepositoryCache([String? repoUrl]) =>
      _repoClient.clearCache(repoUrl);

  /// Last per-repository fetch stats (`repoUrl -> extensionCount`) and errors,
  /// surfaced in the Manage Repositories sheet.
  final Map<String, int> _repoExtensionCounts = {};
  final Map<String, String> _repoLastErrors = {};
  Map<String, int> get repoExtensionCounts => Map.unmodifiable(_repoExtensionCounts);
  Map<String, String> get repoLastErrors => Map.unmodifiable(_repoLastErrors);

  Future<MihonRepositoryFetch> _fetchRepository({
    String? repoUrl,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    final fetched = await _repoClient.fetchAll(
      _repos,
      onlyRepoUrl: repoUrl,
      cancelToken: cancelToken,
      forceRefresh: forceRefresh,
      knownMetadata: _repoMetadataByUrl,
    );
    final installedPkgs = {for (final e in _installed) e.pkg};
    for (final entry in fetched.signaturesByPkg.entries) {
      _claimRepoSignature(
        entry.key,
        entry.value,
        isInstalled: installedPkgs.contains(entry.key),
      );
    }
    if (repoUrl == null) {
      _repoExtensionCounts
        ..clear()
        ..addAll({
          for (final e in fetched.extensionsByRepoUrl.entries)
            (normalizeRepoUrl(e.key) ?? e.key.trim()): e.value.length,
        });
      _repoLastErrors
        ..clear()
        ..addAll({
          for (final e in fetched.errors.entries)
            (normalizeRepoUrl(e.key) ?? e.key.trim()): e.value,
        });
    }
    if (fetched.metadataByRepoUrl.isNotEmpty) {
      var metaChanged = false;
      for (final entry in fetched.metadataByRepoUrl.entries) {
        final key = normalizeRepoUrl(entry.key) ?? entry.key.trim();
        final existing = _repoMetadataByUrl[key];
        final merged =
            existing != null ? existing.mergeWith(entry.value) : entry.value;
        if (existing == null ||
            existing.name != merged.name ||
            existing.shortName != merged.shortName ||
            existing.website != merged.website ||
            existing.iconUrl != merged.iconUrl) {
          _repoMetadataByUrl[key] = merged;
          metaChanged = true;
        }
      }
      if (metaChanged) {
        unawaited(_prefs.setRepoMetadata(_repoMetadataByUrl));
        notifyListeners();
      }
    }

    final parsed = fetched.extensions;
    final errors = fetched.errors;

    // Only keep `_repoSourcesByPkg` / `_repoNamesByPkg` in memory for installed
    // packages (plus backfill newly discovered ones) so 1,500+ Discover entries
    // do not accumulate unboundedly.
    bool hasNewSources = false;
    bool hasNewRepoNames = false;
    for (final ext in parsed) {
      if (!installedPkgs.contains(ext.pkg)) continue;
      if (ext.sources.isNotEmpty) {
        _repoSourcesByPkg[ext.pkg] = ext.sources;
        hasNewSources = true;
      }
      final directName = ext.repoName?.trim() ?? '';
      final resolvedName = directName.isNotEmpty ? directName : ext.repoLabel;
      if (resolvedName.isNotEmpty &&
          resolvedName != 'Local extension' &&
          _repoNamesByPkg[ext.pkg] != resolvedName) {
        _repoNamesByPkg[ext.pkg] = resolvedName;
        hasNewRepoNames = true;
      }
    }
    if (hasNewSources || hasNewRepoNames) {
      _persistSourcesCache();
    }

    final installedByPkg = <String, MihonExtension>{
      for (final e in _installed) e.pkg: e,
    };

    // Index per-repo entries by origin so pinned packages always check their
    // pinned repository first (preventing earlier repos from shadowing updates).
    final perOriginByPkg = <String, Map<String, ({MihonExtension ext, String? sig})>>{};
    for (final repoEntry in fetched.extensionsByRepoUrl.entries) {
      final origin = normalizeRepoOrigin(repoEntry.key);
      if (origin == null) continue;
      final sig = fetched.signaturesByRepoUrl[repoEntry.key];
      final bucket = perOriginByPkg.putIfAbsent(origin, () => {});
      for (final ext in repoEntry.value) {
        bucket.putIfAbsent(ext.pkg, () => (ext: ext, sig: sig));
      }
    }

    final list = <MihonExtension>[];
    final discoverByPkg = <String, MihonExtension>{};
    for (final ext in parsed) {
      final installedMatch = installedByPkg[ext.pkg];
      final isInstalled = installedMatch != null;
      final pinnedOrigin = _pinnedReposByPkg[ext.pkg];
      final pinnedHit = pinnedOrigin != null
          ? (perOriginByPkg[pinnedOrigin]?[ext.pkg])
          : null;
      final candidate = pinnedHit?.ext ?? ext;
      if (pinnedHit != null &&
          pinnedHit.sig != null &&
          pinnedHit.sig!.isNotEmpty) {
        _signaturesByPkg[ext.pkg] = pinnedHit.sig!;
      }
      final hasUpdate = isInstalled &&
          (candidate.versionCode > installedMatch.versionCode) &&
          isUpdateAllowedFromRepo(ext.pkg, candidate.apk);

      final annotated = candidate.copyWith(
        isInstalled: isInstalled,
        hasUpdate: hasUpdate,
        iconBytes: installedMatch?.iconBytes,
      );
      list.add(annotated);
      discoverByPkg[ext.pkg] = annotated;
    }

    // Annotate installed extensions if repo has a newer version available,
    // clear stale `hasUpdate` flags, track obsolete packages, and avoid
    // spurious `notifyListeners()` when nothing changed.
    var installedChanged = false;
    var installedRepoNameChanged = false;
    final allReposSucceeded = errors.isEmpty && _repos.isNotEmpty && repoUrl == null;
    if (allReposSucceeded) {
      _obsoletePackages.clear();
    }
    for (int i = 0; i < _installed.length; i++) {
      final current = _installed[i];
      final pinnedOrigin = _pinnedReposByPkg[current.pkg];
      final pinnedHit = pinnedOrigin != null
          ? (perOriginByPkg[pinnedOrigin]?[current.pkg])
          : null;
      final repoMatch = pinnedHit?.ext ?? discoverByPkg[current.pkg];
      if (repoMatch != null) {
        final nextHasUpdate = repoMatch.versionCode > current.versionCode &&
            isUpdateAllowedFromRepo(current.pkg, repoMatch.apk);
        final nextApk = nextHasUpdate ? repoMatch.apk : current.apk;
        final incomingRepoName = repoMatch.repoName?.trim() ?? '';
        final currentRepoName = current.repoName?.trim() ?? '';
        final shouldAdoptRepoName = incomingRepoName.isNotEmpty &&
            (currentRepoName.isEmpty ||
                (currentRepoName.contains('.') &&
                    !incomingRepoName.contains('.')));
        final nextRepoName =
            shouldAdoptRepoName ? incomingRepoName : current.repoName;
        final shouldAdoptSources =
            current.sources.isEmpty && repoMatch.sources.isNotEmpty;
        final nextSources =
            shouldAdoptSources ? repoMatch.sources : current.sources;

        final changed = nextHasUpdate != current.hasUpdate ||
            nextApk != current.apk ||
            shouldAdoptRepoName ||
            shouldAdoptSources;
        if (shouldAdoptRepoName) {
          _repoNamesByPkg[current.pkg] = incomingRepoName;
          installedRepoNameChanged = true;
        }
        if (changed) {
          _installed[i] = current.copyWith(
            hasUpdate: nextHasUpdate,
            apk: nextApk,
            repoName: nextRepoName,
            sources: nextSources,
          );
          installedChanged = true;
        }
      } else if (allReposSucceeded) {
        _obsoletePackages.add(current.pkg);
        if (current.hasUpdate) {
          _installed[i] = current.copyWith(hasUpdate: false);
          installedChanged = true;
        }
      }
    }
    if (installedRepoNameChanged) {
      _persistSourcesCache();
    }
    if (installedChanged || allReposSucceeded) {
      notifyListeners();
    }

    return MihonRepositoryFetch(extensions: list, errors: errors);
  }

  /// Records which repository fingerprint governs [pkg].
  ///
  /// For already-installed packages that previously had a verified fingerprint,
  /// an unsigned response (e.g. missing `repo.json` or 404 downgrade from
  /// `index.pb` to `index.min.json`) is NOT allowed to silently strip the
  /// trusted fingerprint.
  void _claimRepoSignature(
    String pkg,
    String? fingerprint, {
    bool isInstalled = false,
  }) {
    if (fingerprint == null || fingerprint.isEmpty) {
      if (!isInstalled) {
        _signaturesByPkg.remove(pkg);
      }
    } else {
      _signaturesByPkg[pkg] = fingerprint;
    }
  }

  void _persistSourcesCache() {
    unawaited(
      _prefs.persistInstalledCaches(
        installedPkgs: _installed.map((e) => e.pkg).toSet(),
        repoSourcesByPkg: _repoSourcesByPkg,
        signaturesByPkg: _signaturesByPkg,
        repoNamesByPkg: _repoNamesByPkg,
      ),
    );
  }

  /// SharedPreferences key tracking the last throttled background extension
  /// update check timestamp (epoch milliseconds).
  static const String lastUpdateCheckPrefKey =
      'mihon_ext_last_update_check_ms';

  /// SharedPreferences key tracking the last notified extension update
  /// signature (`pkg:versionCode,...`) so unchanged pending updates never spam
  /// the OS notification shade.
  static const String lastNotifiedUpdateSigPrefKey =
      'mihon_ext_last_notified_update_sig';

  /// Minimum interval between automatic startup extension update checks
  /// (mirrors `AppUpdateService.checkForUpdatesIfDue`'s 12-hour cadence).
  static const Duration extensionUpdateCheckInterval = Duration(hours: 12);

  /// Installed extensions that currently have a verified pinned-repo update ready.
  List<MihonExtension> get pendingUpdates => _installed
      .where((e) => e.hasUpdate && e.apk != null)
      .toList(growable: false);

  /// Number of installed extensions with a verified pinned-repo update ready.
  int get pendingUpdateCount =>
      _installed.where((e) => e.hasUpdate && e.apk != null).length;

  /// Refreshes configured repository indices at most once per
  /// [extensionUpdateCheckInterval] so installed extensions surface `hasUpdate`
  /// on Profile / Extensions without waiting for the user to manually open the
  /// Extensions tab. Respects pinned-repo update security.
  ///
  /// Returns `true` when a refresh actually ran, `false` when skipped (no
  /// installed extensions, no configured repos, or still within throttle window).
  Future<bool> checkForUpdatesIfDue({
    DateTime Function()? now,
    bool force = false,
  }) async {
    if (_installed.isEmpty || _repos.isEmpty) return false;
    final clock = now ?? DateTime.now;
    final currentMs = clock().millisecondsSinceEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!force) {
        final lastMs = prefs.getInt(lastUpdateCheckPrefKey) ?? 0;
        if (lastMs > 0 &&
            currentMs - lastMs < extensionUpdateCheckInterval.inMilliseconds) {
          return false;
        }
      }
      await prefs.setInt(lastUpdateCheckPrefKey, currentMs);
    } catch (_) {
      // Best-effort throttle persistence; still proceed on prefs error.
    }
    await _backgroundBackfillFromRepo(forceRefresh: true);
    await _notifyPendingUpdatesIfNeeded();
    return true;
  }

  Future<void> _notifyPendingUpdatesIfNeeded() async {
    final pending = pendingUpdates;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (pending.isEmpty) {
        await prefs.remove(lastNotifiedUpdateSigPrefKey);
        await _notificationService.cancelExtensionUpdates();
        return;
      }
      final sigParts = [for (final e in pending) '${e.pkg}:${e.versionCode}']
        ..sort();
      final sig = sigParts.join(',');
      if (prefs.getString(lastNotifiedUpdateSigPrefKey) == sig) return;
      final shown = await _notificationService.showExtensionUpdates(
        [for (final e in pending) e.displayName],
      );
      if (shown) {
        await prefs.setString(lastNotifiedUpdateSigPrefKey, sig);
      }
    } catch (_) {
      // Best-effort notification dispatch.
    }
  }

  Future<void> _backgroundBackfillFromRepo({bool forceRefresh = false}) async {
    final cancelToken = CancelToken();
    final timer = Timer(const Duration(seconds: 15), () {
      if (!cancelToken.isCancelled) {
        cancelToken.cancel('backfill timed out');
      }
    });
    try {
      await _fetchRepository(
        forceRefresh: forceRefresh,
        cancelToken: cancelToken,
      );
    } catch (_) {
    } finally {
      timer.cancel();
    }
  }

  // ------------------------------------------------- Extension Source Proxy

  Future<Map<String, dynamic>> getPopular(String sourceId, {int page = 1}) async {
    try {
      final result = await _channel
          .invokeMethod<Map<dynamic, dynamic>>('getPopular', {
        'sourceId': sourceId,
        'page': page,
      }).timeout(_timeoutFor('getPopular'));
      return result != null ? Map<String, dynamic>.from(result) : {'entries': [], 'hasMore': false};
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'getPopular($sourceId, page: $page)',
      );
      rethrow;
    }
  }

  Future<Map<String, dynamic>> getLatest(String sourceId, {int page = 1}) async {
    try {
      final result = await _channel
          .invokeMethod<Map<dynamic, dynamic>>('getLatest', {
        'sourceId': sourceId,
        'page': page,
      }).timeout(_timeoutFor('getLatest'));
      return result != null ? Map<String, dynamic>.from(result) : {'entries': [], 'hasMore': false};
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'getLatest($sourceId, page: $page)',
      );
      rethrow;
    }
  }

  Future<Map<String, dynamic>> search(
    String sourceId,
    String query, {
    int page = 1,
    List<Map<String, dynamic>> filters = const [],
  }) async {
    try {
      final result = await _channel
          .invokeMethod<Map<dynamic, dynamic>>('search', {
        'sourceId': sourceId,
        'query': query,
        'page': page,
        'filters': filters,
      }).timeout(_timeoutFor('search'));
      return result != null ? Map<String, dynamic>.from(result) : {'entries': [], 'hasMore': false};
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'search($sourceId, query: $query, page: $page)',
      );
      return {'entries': [], 'hasMore': false, 'error': describeFailure(e)};
    }
  }

  /// Fetches a series' details from a native extension source.
  ///
  /// [memo] forwards the extension's own opaque state (the live
  /// `SourceEntry.memo`); when the caller passes none, the persistent memo
  /// store supplies the last recorded value for this series so a process
  /// restart or a native LRU eviction never loses it. The response's memo
  /// (null when the extension wrote none) is recorded back into the store.
  Future<Map<String, dynamic>> getDetails(
    String sourceId,
    String url, {
    String? title,
    String? memo,
  }) async {
    try {
      await _memoStore.load();
      final effectiveMemo =
          memo ?? _memoFallback(kind: 'manga', sourceId: sourceId, url: url);
      final result = await _channel
          .invokeMethod<Map<dynamic, dynamic>>('getDetails', {
        'sourceId': sourceId,
        'url': url,
        'title': ?title,
        'memo': effectiveMemo,
      }).timeout(_timeoutFor('getDetails'));
      final Map<String, dynamic> payload =
          result != null ? Map<String, dynamic>.from(result) : <String, dynamic>{};
      _recordRowMemo(payload, kind: 'manga', sourceId: sourceId);
      return payload;
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'getDetails($sourceId, url: $url)',
      );
      return {};
    }
  }

  /// Fetches a series' chapter list from a native extension source.
  ///
  /// The pre-call fallback memo is the SERIES memo (kind `manga`) because
  /// the native host seeds `SManga.memo` for the combined details/chapters
  /// update; each chapter row's own memo (kind `chapter`, row url) is
  /// recorded from the response.
  Future<List<Map<String, dynamic>>> getChapters(
    String sourceId,
    String url, {
    String? title,
    String? memo,
  }) async {
    try {
      await _memoStore.load();
      final effectiveMemo =
          memo ?? _memoFallback(kind: 'manga', sourceId: sourceId, url: url);
      final result = await _channel
          .invokeMethod<List<dynamic>>('getChapters', {
        'sourceId': sourceId,
        'url': url,
        'title': ?title,
        'memo': effectiveMemo,
      }).timeout(_timeoutFor('getChapters'));
      final rows = result != null
          ? result.map((c) => Map<String, dynamic>.from(c as Map)).toList()
          : <Map<String, dynamic>>[];
      for (final row in rows) {
        _recordRowMemo(row, kind: 'chapter', sourceId: sourceId);
      }
      return rows;
    } on PlatformException catch (e) {
      // The native host's typed failure (source threw, guard window
      // elapsed) is a normal source failure, not a crash: forward the
      // reason to the UI instead of logging a junk crash row and
      // swallowing it as "no chapters".
      throw MihonSourceCallException(
        cleanExtensionError(e.message ?? e.code) ?? 'Source request failed',
      );
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'getChapters($sourceId, url: $url)',
      );
      return [];
    }
  }

  /// Fetches a chapter's page list from a native extension source.
  ///
  /// [memo] forwards the chapter's own opaque state (`Chapter.memo`), with
  /// the stored chapter memo as the fallback. Page rows carry no memo to
  /// record - the memo that resolves pages was recorded when the chapter
  /// list was fetched.
  ///
  /// When [lazy] is `true`, the native host returns immediately without
  /// eagerly calling `HttpSource.getImageUrl` for pages whose `imageUrl` is
  /// null; callers resolve individual pages on demand via [resolvePageUrl].
  Future<List<Map<String, dynamic>>> getPages(
    String sourceId,
    String url, {
    String? memo,
    bool lazy = false,
  }) async {
    try {
      await _memoStore.load();
      final effectiveMemo =
          memo ?? _memoFallback(kind: 'chapter', sourceId: sourceId, url: url);
      final result = await _channel
          .invokeMethod<List<dynamic>>('getPages', {
        'sourceId': sourceId,
        'url': url,
        'memo': effectiveMemo,
        if (lazy) 'lazy': true,
      }).timeout(_timeoutFor('getPages'));
      return result != null
          ? result.map((p) => Map<String, dynamic>.from(p as Map)).toList()
          : [];
    } on PlatformException catch (e) {
      // Typed native failure: forward the reason (see getChapters).
      throw MihonSourceCallException(
        cleanExtensionError(e.message ?? e.code) ?? 'Source request failed',
      );
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'getPages($sourceId, url: $url)',
      );
      return [];
    }
  }

  /// Lazily resolves a single deferred page's direct image URL via
  /// `HttpSource.getImageUrl` (cached in native LRU for retries/scrubs).
  Future<String?> resolvePageUrl({
    required String sourceId,
    required int index,
    required String url,
    String? imageUrl,
    bool forceRefresh = false,
  }) async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return imageUrl;
    try {
      final resolved = await _channel
          .invokeMethod<String>('resolvePageUrl', {
        'sourceId': sourceId,
        'index': index,
        'url': url,
        'imageUrl': ?imageUrl,
        if (forceRefresh) 'forceRefresh': true,
      }).timeout(_timeoutFor('resolvePageUrl'));
      final trimmed = resolved?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } on PlatformException catch (e) {
      throw MihonSourceCallException(
        cleanExtensionError(e.message ?? e.code) ?? 'Page URL resolution failed',
      );
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'resolvePageUrl($sourceId, index: $index)',
      );
      return null;
    }
  }

  /// Lazily resolves a batch of deferred page URLs in a single platform-channel
  /// round trip using native `Semaphore(3)` concurrency and the bounded
  /// `resolvedPageUrlCache`.
  ///
  /// Returns a map of `pageIndex -> resolvedImageUrl` for pages that succeeded.
  /// Falls back to single-page [resolvePageUrl] calls if the host does not
  /// implement `resolvePageUrls` (e.g. legacy mock channel handlers in tests).
  /// Explicitly evicts a cached resolved image URL (e.g. after a 403/404 or
  /// expired signed CDN URL on retry).
  Future<void> evictPageUrl({
    required String sourceId,
    required String url,
  }) async {
    if (url.isEmpty || (!kIsWeb && !Platform.isAndroid && !debugMockAndroid)) {
      return;
    }
    try {
      await _channel.invokeMethod<bool>('evictPageUrl', {
        'sourceId': sourceId,
        'url': url,
      });
    } catch (_) {
      // Best-effort cache eviction.
    }
  }

  Future<Map<int, String>> resolvePageUrls({
    required String sourceId,
    required List<Map<String, dynamic>> pages,
    bool forceRefresh = false,
  }) async {
    if (pages.isEmpty) return const <int, String>{};
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) {
      return {
        for (final p in pages)
          if (p['index'] is int &&
              p['imageUrl'] is String &&
              (p['imageUrl'] as String).trim().isNotEmpty)
            p['index'] as int: (p['imageUrl'] as String).trim(),
      };
    }
    try {
      final raw = await _channel
          .invokeMethod<Map<Object?, Object?>>('resolvePageUrls', {
        'sourceId': sourceId,
        'pages': pages,
        if (forceRefresh) 'forceRefresh': true,
      }).timeout(_timeoutFor('resolvePageUrls'));
      if (raw == null || raw.isEmpty) return const <int, String>{};
      final out = <int, String>{};
      raw.forEach((k, v) {
        final idx = k is int ? k : (k is num ? k.toInt() : int.tryParse('$k'));
        final url = v?.toString().trim();
        if (idx != null && url != null && url.isNotEmpty) {
          out[idx] = url;
        }
      });
      return out;
    } on MissingPluginException {
      // Fallback for test harnesses that only mock single-page `resolvePageUrl`.
      final out = <int, String>{};
      for (final p in pages) {
        final idx = p['index'] is num ? (p['index'] as num).toInt() : null;
        final pageUrl = p['url']?.toString() ?? '';
        final existing = p['imageUrl']?.toString();
        if (idx == null) continue;
        final resolved = await resolvePageUrl(
          sourceId: sourceId,
          index: idx,
          url: pageUrl,
          imageUrl: existing,
        );
        if (resolved != null && resolved.isNotEmpty) {
          out[idx] = resolved;
        }
      }
      return out;
    } on PlatformException catch (e) {
      throw MihonSourceCallException(
        cleanExtensionError(e.message ?? e.code) ??
            'Batch page URL resolution failed',
      );
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'resolvePageUrls($sourceId, count: ${pages.length})',
      );
      return const <int, String>{};
    }
  }

  /// Streams an image URL through the extension's native OkHttp client
  /// (HTTP/2, DoH, Cloudflare cookies, and custom image interceptors) into a
  /// deduplicated disk cache file and returns its absolute file path.
  Future<String?> fetchImageToFile({
    required String sourceId,
    required String url,
    String? pageUrl,
    int pageIndex = 0,
    String pool = 'reader',
    bool forceRefresh = false,
    String? tag,
  }) async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return null;
    try {
      final path = await _channel
          .invokeMethod<String>('fetchImageToFile', {
        'sourceId': sourceId,
        'url': url,
        if (pageUrl != null && pageUrl.isNotEmpty) 'pageUrl': pageUrl,
        if (pageIndex > 0) 'pageIndex': pageIndex,
        'pool': pool,
        if (forceRefresh) 'forceRefresh': true,
        'tag': ?tag,
      }).timeout(_timeoutFor('fetchImageToFile'));
      final trimmed = path?.trim();
      return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    } on PlatformException catch (e) {
      throw MihonSourceCallException(
        cleanExtensionError(e.message ?? e.code) ?? 'Image download failed',
      );
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'fetchImageToFile($sourceId, pool: $pool)',
      );
      rethrow;
    }
  }

  /// Cancels in-flight native OkHttp image fetches matching [tag] (or all
  /// tagged fetches when [tag] is omitted). When [keepUrls] is provided with a
  /// non-null [tag], preserves active fetches inside [keepUrls] and cancels
  /// only abandoned URLs outside the window (Mihon scrub cancellation).
  /// Best-effort; never throws.
  Future<void> cancelImageFetches({
    String? tag,
    Iterable<String>? keepUrls,
  }) async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return;
    try {
      await _channel
          .invokeMethod<bool>('cancelImageFetches', {
        'tag': ?tag,
        if (keepUrls != null) 'keepUrls': keepUrls.toList(growable: false),
      }).timeout(_timeoutFor('cancelImageFetches'));
    } catch (_) {}
  }

  /// The persistent store's memo for [kind]/[url] - the fallback when the
  /// caller passes no explicit memo. Never throws: a store failure must
  /// not take the channel call down with it.
  String? _memoFallback({
    required String kind,
    required String sourceId,
    required String url,
  }) {
    try {
      return _memoStore.memoFor(sourceId: sourceId, kind: kind, url: url);
    } catch (_) {
      return null;
    }
  }

  /// Records a response row's `memo` (the native host serializes it as a
  /// string, null when the extension wrote none) into the persistent store
  /// under the row's own url. Best-effort; never throws.
  void _recordRowMemo(
    Map<String, dynamic> row, {
    required String kind,
    required String sourceId,
  }) {
    final memo = row['memo'];
    if (memo is! String || memo.isEmpty) return;
    final url = row['url']?.toString() ?? '';
    if (url.isEmpty) return;
    try {
      _memoStore.recordMemo(
        sourceId: sourceId,
        kind: kind,
        url: url,
        memo: memo,
      );
    } catch (_) {}
  }

  final Map<String, List<MihonFilter>> _filtersCache = {};

  /// Returns a fresh clone of cached non-empty filters for [sourceId], or
  /// `null` if not cached yet. Used by filter sheets to render on Frame 0
  /// without waiting for the sheet entrance animation or a MethodChannel hop.
  List<MihonFilter>? cachedFilters(String sourceId) {
    final cached = _filtersCache[sourceId];
    if (cached == null || cached.isEmpty) return null;
    return MihonFilter.cloneAll(cached);
  }

  /// Loads one extension's filter tree.
  ///
  /// The host always serializes the FULL list, so an empty result is never
  /// "nothing selected" - it is either a source without filters or a failure.
  /// [MihonFilterFetch.error] carries the native reason so the sheets can say
  /// what actually broke instead of a generic "no filters".
  Future<MihonFilterFetch> getFilters(
    String sourceId, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = cachedFilters(sourceId);
      if (cached != null) {
        return MihonFilterFetch(filters: cached);
      }
    }
    try {
      final raw = await _channel
          .invokeMethod<dynamic>('getFilters', {
        'sourceId': sourceId,
        if (forceRefresh) 'forceRefresh': true,
      }).timeout(_timeoutFor('getFilters'));
      // The host replies `{filters, error}`; older builds replied with a bare
      // list, and both shapes are accepted so a stale APK never breaks the UI.
      final MihonFilterFetch result;
      if (raw is Map) {
        result = MihonFilterFetch(
          filters: _parseFilterList(raw['filters']),
          error: cleanExtensionError(raw['error']),
        );
      } else {
        result = MihonFilterFetch(filters: _parseFilterList(raw));
      }
      // Only cache complete filter lists: extensions that fetch genres lazily
      // (e.g. Madara/MangaThemesia) return empty lists or a "Press 'Reset' to
      // show genres" placeholder before their first background load completes.
      if (result.filters.isNotEmpty &&
          !mihonFiltersNeedLazyRetry(result.filters)) {
        _filtersCache[sourceId] = MihonFilter.cloneAll(result.filters);
      } else if (forceRefresh && result.filters.isEmpty) {
        _filtersCache.remove(sourceId);
      }
      return result;
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'getFilters($sourceId)',
      );
      rethrow;
    }
  }

  static List<MihonFilter> _parseFilterList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((f) => MihonFilter.fromJson(Map<String, dynamic>.from(f)))
        .toList();
  }

  /// Turns a native `error` field into a displayable message (or null).
  static String? cleanExtensionError(dynamic raw) {
    if (raw is! String) return null;
    final text = raw.trim();
    return text.isEmpty ? null : text;
  }

  /// Human-readable one-liner for a failure crossing the native boundary.
  static String describeFailure(Object error) {
    if (error is PlatformException) {
      final message = error.message?.trim();
      if (message != null && message.isNotEmpty) return message;
      return error.code;
    }
    if (error is TimeoutException) {
      final seconds = error.duration?.inSeconds;
      if (seconds != null && seconds > 0) {
        return 'the extension did not answer within ${seconds}s';
      }
      final message = error.message?.trim();
      // Future.timeout fills the message with the SDK's own boilerplate, which
      // adds nothing the reader can act on; treat it as no message.
      if (message != null && message.isNotEmpty && message != 'Future not completed') {
        return message;
      }
      return 'the extension timed out';
    }
    final text = error.toString().replaceFirst('Exception: ', '').trim();
    return text.isEmpty ? 'unknown extension error' : text;
  }

  /// [url] is optional: when supplied (a series or image URL), the native
  /// host also folds any `cf_clearance` cookie held for that host into the
  /// reply, together with the exact UA the solver used to mint it. Omitting
  /// it keeps the historical "source headers only" behaviour.
  Future<Map<String, String>> getImageHeaders(
    String sourceId, {
    String? url,
  }) async {
    try {
      final result = await _channel
          .invokeMethod<Map<dynamic, dynamic>>('getImageHeaders', {
        'sourceId': sourceId,
        'url': ?url,
      }).timeout(_timeoutFor('getImageHeaders'));
      return result != null
          ? result.map((k, v) => MapEntry(k.toString(), v.toString()))
          : {};
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'MihonExtensionService',
        context: 'getImageHeaders($sourceId)',
      );
      return {};
    }
  }

  static const String dohProviderPrefKey = 'koma_doh_provider';

  Future<void> clearCache({bool clearCookies = true}) async {
    _filtersCache.clear();
    ChapterPrewarmService.instance.clear();
    MihonNativeImageProvider.clearResolvedPaths();
    try {
      await MihonPageListCache.instance.clear();
    } catch (_) {}
    try {
      await _channel
          .invokeMethod<bool>('clearCache', {'clearCookies': clearCookies})
          .timeout(_timeoutFor('clearCache'));
    } catch (_) {}
  }

  /// Approximate bytes stored in a specific native image cache pool
  /// (`'cover'`, `'reader'`, or `'tiles'`).
  Future<int> getNativeImageCacheBytes(String pool) async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return 0;
    try {
      final bytes = await _channel
          .invokeMethod<int>('getNativeImageCacheBytes', {'pool': pool})
          .timeout(_timeoutFor('getNativeImageCacheBytes'));
      return bytes ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Clears a specific native image cache pool (`'cover'`, `'reader'`, `'tiles'`).
  Future<void> clearNativeImagePool(String pool) async {
    MihonNativeImageProvider.clearResolvedPaths(pool: pool);
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return;
    try {
      await _channel
          .invokeMethod<bool>('clearNativeImagePool', {'pool': pool})
          .timeout(_timeoutFor('clearNativeImagePool'));
    } catch (_) {}
  }

  /// Clears HTTP response cache, handler memos, and resolved page lists
  /// without wiping user logins or solved Cloudflare cookies.
  Future<void> clearHttpAndPageCache() => clearCache(clearCookies: false);

  /// Clears all extension cookies, Cloudflare clearance UA entries, and
  /// Android WebView site storage.
  Future<void> clearAllCookies() async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return;
    try {
      await _channel
          .invokeMethod<bool>('clearCookies')
          .timeout(_timeoutFor('clearCookies'));
    } catch (_) {}
  }

  /// Approximate bytes stored in the native OkHttp disk cache.
  Future<int> getHttpCacheSize() async {
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return 0;
    try {
      final bytes = await _channel
          .invokeMethod<int>('getHttpCacheSize')
          .timeout(_timeoutFor('getHttpCacheSize'));
      return bytes ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Returns the persisted DNS-over-HTTPS provider id (`off`, `cloudflare`,
  /// `quad9`, `adguard`, `google`).
  Future<String> getDohProvider() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(dohProviderPrefKey);
      if (stored != null && stored.isNotEmpty) return stored;
    } catch (_) {}
    if (!kIsWeb && !Platform.isAndroid && !debugMockAndroid) return 'off';
    try {
      final native = await _channel
          .invokeMethod<String>('getDohProvider')
          .timeout(_timeoutFor('getDohProvider'));
      return (native != null && native.isNotEmpty) ? native : 'off';
    } catch (_) {
      return 'off';
    }
  }

  /// Persists and applies a DNS-over-HTTPS provider (`off`, `cloudflare`,
  /// `quad9`, `adguard`, `google`) immediately on the native `NetworkHelper`.
  Future<String> setDohProvider(String provider) async {
    final normalized = provider.trim().toLowerCase();
    final safe = const {'off', 'cloudflare', 'quad9', 'adguard', 'google'}
            .contains(normalized)
        ? normalized
        : 'off';
    var applied = safe;
    if (kIsWeb || Platform.isAndroid || debugMockAndroid) {
      try {
        applied = await _channel
                .invokeMethod<String>('setDohProvider', {'provider': safe})
                .timeout(_timeoutFor('setDohProvider')) ??
            safe;
      } catch (_) {
        applied = safe;
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(dohProviderPrefKey, applied);
    } catch (_) {}
    return applied;
  }
}
