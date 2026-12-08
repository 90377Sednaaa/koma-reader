import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Default GitHub `owner/repo` slug for update checks, release notes, and
/// issue links. Can be overridden at build time with:
/// `--dart-define=KOMA_GITHUB_REPO=90377Sednaaa/<your-repo>`
const String kDefaultGithubRepo = String.fromEnvironment(
  'KOMA_GITHUB_REPO',
  defaultValue: '90377Sednaaa/koma-reader',
);

/// One parsed item inside a [ReleaseNoteSection], preserving inline Markdown
/// (`**bold**` and `` `code` ``) and bullet nesting level.
class ReleaseNoteItem {
  const ReleaseNoteItem({
    required this.markdown,
    this.indentLevel = 0,
  });

  final String markdown;
  final int indentLevel;
}

/// A grouped section of release notes (e.g. `Added`, `Improved`, `Fixed`).
class ReleaseNoteSection {
  const ReleaseNoteSection({
    this.heading,
    required this.items,
  });

  /// Section title, or null for ungrouped top-level bullets.
  final String? heading;
  final List<ReleaseNoteItem> items;
}

/// Metadata for a published GitHub release.
class AppReleaseInfo {
  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.name,
    required this.body,
    required this.htmlUrl,
    this.downloadUrl,
    this.downloadSizeBytes,
    this.publishedAt,
  });

  final String tagName;
  final String version;
  final String name;
  final String body;
  final Uri htmlUrl;
  final Uri? downloadUrl;
  final int? downloadSizeBytes;
  final DateTime? publishedAt;

  /// Clean, user-facing bullet summary parsed from [body].
  List<String> get summarizedNotes =>
      AppUpdateService.summarizeReleaseNotes(body);

  /// Grouped sections preserving headings, nested bullets, and inline Markdown.
  List<ReleaseNoteSection> get parsedSections =>
      AppUpdateService.parseReleaseNotes(body);
}

/// Outcome of handing a downloaded update APK to Android's package installer.
enum ApkInstallStatus {
  launched,
  needsPermission,
  unsupported,
  failed,
}

/// Outcome of checking GitHub Releases for a newer version of Koma.
enum UpdateCheckStatus {
  upToDate,
  updateAvailable,
  noReleasesYet,
  error,
}

/// Result returned by [AppUpdateService.checkForUpdates].
class UpdateCheckResult {
  const UpdateCheckResult._({
    required this.status,
    this.release,
    this.errorMessage,
  });

  const UpdateCheckResult.upToDate({AppReleaseInfo? release})
      : this._(status: UpdateCheckStatus.upToDate, release: release);

  const UpdateCheckResult.updateAvailable(AppReleaseInfo release)
      : this._(status: UpdateCheckStatus.updateAvailable, release: release);

  const UpdateCheckResult.noReleasesYet()
      : this._(status: UpdateCheckStatus.noReleasesYet);

  const UpdateCheckResult.error(String message)
      : this._(status: UpdateCheckStatus.error, errorMessage: message);

  final UpdateCheckStatus status;
  final AppReleaseInfo? release;
  final String? errorMessage;
}

/// Checks GitHub Releases for newer versions and builds repository URLs.
class AppUpdateService {
  AppUpdateService({
    this.dio,
    String? repoSlug,
  }) : _repoSlug = _normalizeSlug(repoSlug ?? kDefaultGithubRepo);

  static final AppUpdateService instance = AppUpdateService();

  /// Shared HTTP client reused across update checks, changelog fetches, and
  /// APK downloads for TLS/HTTP2 connection pooling.
  static final Dio _sharedDio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 15),
    receiveTimeout: const Duration(seconds: 15),
    sendTimeout: const Duration(seconds: 15),
  ));

  static const MethodChannel _updaterChannel =
      MethodChannel('koma/app_updater');
  static const String keyLastCheckMs = 'app_update_last_check_ms';
  static const String keyDismissedTag = 'app_update_dismissed_tag';

  final Dio? dio;
  final String _repoSlug;

  String get repoSlug => _repoSlug;

  Uri get repoUrl => Uri.https('github.com', '/$_repoSlug');

  Uri get releasesUrl => Uri.https('github.com', '/$_repoSlug/releases');

  Uri get issuesUrl => Uri.https('github.com', '/$_repoSlug/issues');

  /// Builds a pre-filled GitHub Issue URL targeting `.github/ISSUE_TEMPLATE/bug_report.yml`.
  Uri buildBugReportUrl({
    required String appVersion,
    String? deviceInfo,
    String? crashLog,
  }) {
    final params = <String, String>{
      'template': 'bug_report.yml',
      if (appVersion.trim().isNotEmpty) 'version': appVersion.trim(),
      if (deviceInfo != null && deviceInfo.trim().isNotEmpty)
        'device': deviceInfo.trim(),
    };
    if (crashLog != null && crashLog.trim().isNotEmpty) {
      final trimmed = crashLog.trim();
      params['logs'] = trimmed.length > 1800
          ? '${trimmed.substring(0, 1800)}\n...(truncated)'
          : trimmed;
    }
    return Uri.https('github.com', '/$_repoSlug/issues/new', params);
  }

  /// Builds the GitHub release tag URL for [version] (e.g. `.../releases/tag/v2.11.2`).
  Uri releaseTagUrl(String version) {
    final clean = stripVersionDecorations(version);
    return Uri.https('github.com', '/$_repoSlug/releases/tag/v$clean');
  }

  /// Strips leading `v`, `+build` metadata, and `- Stable` / `- Beta` labels.
  static String stripVersionDecorations(String raw) {
    var value = raw.trim();
    if (value.startsWith('v') || value.startsWith('V')) {
      value = value.substring(1);
    }
    value = value.replaceAll(
      RegExp(r'\s*-\s*(Stable|Beta)\s*$', caseSensitive: false),
      '',
    );
    final plusIndex = value.indexOf('+');
    if (plusIndex != -1) {
      value = value.substring(0, plusIndex);
    }
    return value.trim();
  }

  /// Compares two version tags/strings (`> 0` if [candidate] is newer than [current]).
  static int compareSemver(String candidate, String current) {
    final a = _ParsedSemver.parse(stripVersionDecorations(candidate));
    final b = _ParsedSemver.parse(stripVersionDecorations(current));
    if (a.major != b.major) return a.major.compareTo(b.major);
    if (a.minor != b.minor) return a.minor.compareTo(b.minor);
    if (a.patch != b.patch) return a.patch.compareTo(b.patch);

    if (a.preRelease.isEmpty && b.preRelease.isEmpty) return 0;
    if (a.preRelease.isEmpty) return 1;
    if (b.preRelease.isEmpty) return -1;

    final len = a.preRelease.length < b.preRelease.length
        ? a.preRelease.length
        : b.preRelease.length;
    for (var i = 0; i < len; i++) {
      final left = a.preRelease[i];
      final right = b.preRelease[i];
      final leftInt = int.tryParse(left);
      final rightInt = int.tryParse(right);
      if (leftInt != null && rightInt != null) {
        if (leftInt != rightInt) return leftInt.compareTo(rightInt);
      } else {
        final cmp = left.compareTo(right);
        if (cmp != 0) return cmp;
      }
    }
    return a.preRelease.length.compareTo(b.preRelease.length);
  }

  /// Queries GitHub's latest release endpoint and compares it against [currentVersion].
  Future<UpdateCheckResult> checkForUpdates({
    required String currentVersion,
  }) async {
    final dioClient = dio ?? _sharedDio;
    try {
      final uri = Uri.https('api.github.com', '/repos/$_repoSlug/releases/latest');
      final response = await dioClient.getUri<dynamic>(
        uri,
        options: Options(
          headers: const {
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
          },
          receiveTimeout: const Duration(seconds: 12),
          sendTimeout: const Duration(seconds: 12),
          validateStatus: (_) => true,
        ),
      );

      final statusCode = response.statusCode ?? 0;
      if (statusCode == 404) {
        return const UpdateCheckResult.noReleasesYet();
      }
      if (statusCode == 403 || statusCode == 429) {
        return const UpdateCheckResult.error(
          'GitHub rate limit reached. Try again later.',
        );
      }
      if (statusCode != 200) {
        return UpdateCheckResult.error(
          'Could not check for updates (HTTP $statusCode).',
        );
      }

      final rawData = response.data;
      final decoded = rawData is String ? jsonDecode(rawData) : rawData;
      if (decoded is! Map<String, dynamic>) {
        return const UpdateCheckResult.error('Invalid response from GitHub.');
      }
      if (decoded['draft'] == true) {
        return const UpdateCheckResult.noReleasesYet();
      }

      final tagName = (decoded['tag_name'] as String? ?? '').trim();
      if (tagName.isEmpty) {
        return const UpdateCheckResult.error('Latest release has no version tag.');
      }

      final htmlUrl =
          Uri.tryParse((decoded['html_url'] as String? ?? '').trim()) ??
              releaseTagUrl(tagName);
      final cleanVersion = stripVersionDecorations(tagName);
      final name = (decoded['name'] as String? ?? '').trim();
      final body = (decoded['body'] as String? ?? '').trim();
      final publishedAt = DateTime.tryParse(
        (decoded['published_at'] as String? ?? '').trim(),
      );
      final abis = await supportedAbis();
      final picked = _pickPreferredApk(decoded['assets'], supportedAbis: abis);

      final release = AppReleaseInfo(
        tagName: tagName,
        version: cleanVersion,
        name: name.isEmpty ? tagName : name,
        body: body,
        htmlUrl: htmlUrl,
        downloadUrl: picked?.url,
        downloadSizeBytes: picked?.sizeBytes,
        publishedAt: publishedAt,
      );

      if (compareSemver(tagName, currentVersion) > 0) {
        return UpdateCheckResult.updateAvailable(release);
      }
      return UpdateCheckResult.upToDate(release: release);
    } on TimeoutException {
      return const UpdateCheckResult.error(
        'Update check timed out. Check your connection.',
      );
    } on SocketException {
      return const UpdateCheckResult.error(
        'No internet connection. Try again when online.',
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        return const UpdateCheckResult.error(
          'Update check timed out. Check your connection.',
        );
      }
      if (e.type == DioExceptionType.connectionError ||
          e.error is SocketException) {
        return const UpdateCheckResult.error(
          'No internet connection. Try again when online.',
        );
      }
      return const UpdateCheckResult.error(
        'Network error while contacting GitHub.',
      );
    } on FormatException {
      return const UpdateCheckResult.error('Could not parse GitHub release data.');
    }
  }

  /// Fetches a specific published release by [version] (e.g. `"1.0.2"`) so
  /// "What's new" can render the summarized changelog in-app.
  Future<AppReleaseInfo?> fetchReleaseByTag(String version) async {
    final clean = stripVersionDecorations(version);
    if (clean.isEmpty) return null;
    final dioClient = dio ?? _sharedDio;
    try {
      final uri =
          Uri.https('api.github.com', '/repos/$_repoSlug/releases/tags/v$clean');
      final response = await dioClient.getUri<dynamic>(
        uri,
        options: Options(
          headers: const {
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
          },
          validateStatus: (_) => true,
        ),
      );
      if ((response.statusCode ?? 0) != 200) return null;
      final rawData = response.data;
      final decoded = rawData is String ? jsonDecode(rawData) : rawData;
      if (decoded is! Map<String, dynamic>) return null;
      final tagName = (decoded['tag_name'] as String? ?? 'v$clean').trim();
      final htmlUrl =
          Uri.tryParse((decoded['html_url'] as String? ?? '').trim()) ??
              releaseTagUrl(tagName);
      final name = (decoded['name'] as String? ?? '').trim();
      final body = (decoded['body'] as String? ?? '').trim();
      final publishedAt = DateTime.tryParse(
        (decoded['published_at'] as String? ?? '').trim(),
      );
      final picked = _pickPreferredApk(decoded['assets']);
      return AppReleaseInfo(
        tagName: tagName,
        version: stripVersionDecorations(tagName),
        name: name.isEmpty ? tagName : name,
        body: body,
        htmlUrl: htmlUrl,
        downloadUrl: picked?.url,
        downloadSizeBytes: picked?.sizeBytes,
        publishedAt: publishedAt,
      );
    } catch (_) {
      return null;
    }
  }

  /// Background startup update check. Runs at most once per [minInterval] and
  /// suppresses releases the user already dismissed with "Later".
  Future<AppReleaseInfo?> checkForUpdatesIfDue({
    required String currentVersion,
    SharedPreferences? prefs,
    DateTime? now,
    Duration minInterval = const Duration(hours: 12),
    bool force = false,
  }) async {
    if (!force && Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      final clock = now ?? DateTime.now();
      if (!force) {
        final lastMs = store.getInt(keyLastCheckMs);
        if (lastMs != null && lastMs > 0) {
          final elapsed = clock.difference(
            DateTime.fromMillisecondsSinceEpoch(lastMs),
          );
          if (elapsed < minInterval) return null;
        }
      }
      final result = await checkForUpdates(currentVersion: currentVersion);
      if (result.status != UpdateCheckStatus.error) {
        await store.setInt(keyLastCheckMs, clock.millisecondsSinceEpoch);
      }
      if (result.status != UpdateCheckStatus.updateAvailable) return null;
      final release = result.release!;
      final dismissed = store.getString(keyDismissedTag);
      if (!force && dismissed == release.tagName) return null;
      return release;
    } catch (_) {
      return null;
    }
  }

  /// Remembers that the user dismissed [tagName] so startup checks stay quiet
  /// until a newer release is published.
  Future<void> dismissVersion(
    String tagName, {
    SharedPreferences? prefs,
  }) async {
    try {
      final store = prefs ?? await SharedPreferences.getInstance();
      await store.setString(keyDismissedTag, tagName);
    } catch (_) {}
  }

  /// Returns Android's `Build.SUPPORTED_ABIS` in priority order, or an empty
  /// list on non-Android platforms / tests.
  Future<List<String>> supportedAbis() async {
    if (!Platform.isAndroid) return const [];
    try {
      final abis =
          await _updaterChannel.invokeListMethod<String>('getSupportedAbis');
      return abis ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// Downloads [release.downloadUrl] into app cache with progress callbacks
  /// and atomic `.part` -> `.apk` rename. Returns the local APK file path.
  Future<String> downloadApk(
    AppReleaseInfo release, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
    Future<Directory> Function()? tempDirResolver,
  }) async {
    final url = release.downloadUrl;
    if (url == null) {
      throw StateError('Release ${release.tagName} has no downloadable APK.');
    }
    final dir = await (tempDirResolver ?? getTemporaryDirectory)();
    final safeVersion =
        release.version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    final target = File('${dir.path}/koma-update-$safeVersion.apk');
    final part = File('${dir.path}/koma-update-$safeVersion.apk.part');
    if (await part.exists()) {
      try {
        await part.delete();
      } catch (_) {}
    }

    final dioClient = dio ?? _sharedDio;
    try {
      await dioClient.downloadUri(
        url,
        part.path,
        options: Options(receiveTimeout: const Duration(minutes: 5)),
        cancelToken: cancelToken,
        deleteOnError: true,
        onReceiveProgress: (received, total) {
          final effectiveTotal =
              total > 0 ? total : (release.downloadSizeBytes ?? -1);
          onProgress?.call(received, effectiveTotal);
        },
      );
      if (await target.exists()) {
        await target.delete();
      }
      await part.rename(target.path);
      return target.path;
    } catch (_) {
      if (await part.exists()) {
        try {
          await part.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Hands a locally downloaded APK to Android's system package installer
  /// without leaving the app to an external browser.
  Future<ApkInstallStatus> installApk(String filePath) async {
    if (!Platform.isAndroid) return ApkInstallStatus.unsupported;
    try {
      final result = await _updaterChannel.invokeMethod<String>(
        'installApk',
        {'path': filePath},
      );
      return switch (result) {
        'launched' => ApkInstallStatus.launched,
        'needs_permission' => ApkInstallStatus.needsPermission,
        _ => ApkInstallStatus.failed,
      };
    } catch (_) {
      return ApkInstallStatus.failed;
    }
  }

  /// Converts raw GitHub release notes (including `generate_release_notes`
  /// output) into concise, readable bullet points.
  static List<String> summarizeReleaseNotes(String rawBody) {
    final trimmed = rawBody.trim();
    if (trimmed.isEmpty) return const [];

    final bullets = <String>[];
    final seen = <String>{};
    var inNewContributors = false;

    for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;

      // Skip markdown horizontal rules, callout blockquotes, and GitHub boilerplate headings.
      if (RegExp(r'^[-*_]{3,}$').hasMatch(line)) continue;
      if (line.startsWith('>')) continue;
      if (line.startsWith('#')) {
        final heading = line.replaceFirst(RegExp(r'^#+\s*'), '').toLowerCase();
        inNewContributors = heading.contains('new contributor');
        continue;
      }
      if (inNewContributors) continue;
      if (line.toLowerCase().contains('full changelog')) continue;

      // Strip bullet markers (`* `, `- `, `• `, `1. `).
      line = line.replaceFirst(RegExp(r'^(?:[-*•]|\d+\.)\s+'), '');

      // Strip GitHub auto-generated trailing "by @user in https://..." & PR links.
      line = line.replaceAll(
        RegExp(r'\s+by\s+@[\w-]+\s+in\s+https?://\S+\s*$', caseSensitive: false),
        '',
      );
      line = line.replaceAll(RegExp(r'\s*\(https?://\S+\)\s*$'), '');
      line = line.replaceAll(RegExp(r'\s*https?://\S+\s*$'), '');
      // Strip markdown formatting noise (`**`, `__`, backticks).
      line = line.replaceAll('**', '').replaceAll('__', '').replaceAll('`', '');
      line = line.trim();
      if (line.isEmpty) continue;

      // Skip internal version-bump / handoff-only commits in auto notes.
      final lower = line.toLowerCase();
      if (lower.startsWith('chore(release):') ||
          lower.startsWith('docs: phase') ||
          lower.startsWith('merge pull request') ||
          lower.startsWith('merge branch')) {
        continue;
      }

      // Convert conventional commit prefix (`feat(backup): foo` -> `Backup: Foo`).
      final conv = RegExp(
        r'^(?:feat|fix|perf|refactor|style|docs|chore|build|ci)(?:\(([^)]+)\))?!?:\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(line);
      if (conv != null) {
        final scope = conv.group(1)?.trim() ?? '';
        var desc = conv.group(2)?.trim() ?? '';
        if (desc.isEmpty) continue;
        desc = desc[0].toUpperCase() + desc.substring(1);
        if (scope.isNotEmpty) {
          final cleanScope = scope[0].toUpperCase() + scope.substring(1);
          line = '$cleanScope: $desc';
        } else {
          line = desc;
        }
      } else {
        line = line[0].toUpperCase() + line.substring(1);
      }

      if (seen.add(line.toLowerCase())) {
        bullets.add(line);
      }
    }
    return bullets;
  }

  /// Parses GitHub release Markdown into grouped [ReleaseNoteSection]s while
  /// preserving section headings (`### Added`, `### Fixed`, etc.), nested
  /// sub-bullets, and inline `**bold**` / `` `code` `` markup.
  static List<ReleaseNoteSection> parseReleaseNotes(String rawBody) {
    final trimmed = rawBody.trim();
    if (trimmed.isEmpty) return const [];

    final sections = <ReleaseNoteSection>[];
    String? currentHeading;
    var currentItems = <ReleaseNoteItem>[];
    final seen = <String>{};
    var inNewContributors = false;

    void flushSection() {
      if (currentItems.isNotEmpty) {
        sections.add(
          ReleaseNoteSection(
            heading: currentHeading,
            items: List<ReleaseNoteItem>.unmodifiable(currentItems),
          ),
        );
        currentItems = <ReleaseNoteItem>[];
      }
    }

    for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      // Skip markdown horizontal rules and GitHub callout blocks (e.g. > [!TIP]).
      if (RegExp(r'^[-*_]{3,}$').hasMatch(line)) continue;
      if (line.startsWith('>')) continue;
      if (line.toLowerCase().contains('full changelog')) continue;

      if (line.startsWith('#')) {
        final headingText = line.replaceFirst(RegExp(r'^#+\s*'), '').trim();
        final lowerHeading = headingText.toLowerCase();
        inNewContributors = lowerHeading.contains('new contributor');
        if (inNewContributors ||
            headingText.isEmpty ||
            lowerHeading == "what's changed" ||
            lowerHeading == 'whats changed' ||
            lowerHeading == 'changelog') {
          continue;
        }
        flushSection();
        currentHeading = headingText;
        continue;
      }
      if (inNewContributors) continue;

      // Measure leading indentation (tabs count as 2 spaces) for sub-bullets.
      final expandedLeading = rawLine.replaceAll('\t', '  ');
      final leadingSpaces =
          expandedLeading.length - expandedLeading.trimLeft().length;
      final isBullet = RegExp(r'^(?:[-*•]|\d+\.)\s+').hasMatch(line);
      final indentLevel = (isBullet && leadingSpaces >= 2) ? 1 : 0;

      var text = line.replaceFirst(RegExp(r'^(?:[-*•]|\d+\.)\s+'), '');

      // Strip GitHub auto-generated trailing "by @user in https://..." & PR links.
      text = text.replaceAll(
        RegExp(r'\s+by\s+@[\w-]+\s+in\s+https?://\S+\s*$',
            caseSensitive: false),
        '',
      );
      text = text.replaceAll(RegExp(r'\s*\(https?://\S+\)\s*$'), '');
      text = text.replaceAll(RegExp(r'\s*https?://\S+\s*$'), '');
      text = text.trim();
      if (text.isEmpty) continue;

      // Skip internal version-bump / handoff-only commits in auto notes.
      final lower = text.toLowerCase();
      if (lower.startsWith('chore(release):') ||
          lower.startsWith('docs: phase') ||
          lower.startsWith('merge pull request') ||
          lower.startsWith('merge branch')) {
        continue;
      }

      // Convert conventional commit prefix (`feat(backup): foo` -> `**Backup:** Foo`).
      final conv = RegExp(
        r'^(?:feat|fix|perf|refactor|style|docs|chore|build|ci)(?:\(([^)]+)\))?!?:\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(text);
      if (conv != null) {
        final scope = conv.group(1)?.trim() ?? '';
        var desc = conv.group(2)?.trim() ?? '';
        if (desc.isEmpty) continue;
        desc = desc[0].toUpperCase() + desc.substring(1);
        if (scope.isNotEmpty) {
          final cleanScope = scope[0].toUpperCase() + scope.substring(1);
          text = '**$cleanScope:** $desc';
        } else {
          text = desc;
        }
      } else if (!text.startsWith('**') && !text.startsWith('`')) {
        text = text[0].toUpperCase() + text.substring(1);
      }

      final dedupeKey =
          text.replaceAll('**', '').replaceAll('`', '').toLowerCase();
      if (seen.add(dedupeKey)) {
        currentItems.add(
          ReleaseNoteItem(markdown: text, indentLevel: indentLevel),
        );
      }
    }

    flushSection();
    return sections;
  }

  static ({Uri url, int? sizeBytes})? _pickPreferredApk(
    dynamic rawAssets, {
    List<String> supportedAbis = const [],
  }) {
    if (rawAssets is! List) return null;
    final apks = <({String name, Uri url, int? sizeBytes})>[];
    for (final item in rawAssets) {
      if (item is! Map) continue;
      final name = (item['name'] as String? ?? '').toLowerCase();
      final urlStr = (item['browser_download_url'] as String? ?? '').trim();
      if (!name.endsWith('.apk') || urlStr.isEmpty) continue;
      final uri = Uri.tryParse(urlStr);
      if (uri == null) continue;
      final rawSize = item['size'];
      final sizeBytes = rawSize is num ? rawSize.toInt() : null;
      apks.add((name: name, url: uri, sizeBytes: sizeBytes));
    }
    if (apks.isEmpty) return null;

    // Match the device's supported ABIs in priority order first.
    for (final abi in supportedAbis) {
      final needle = abi.toLowerCase();
      for (final apk in apks) {
        if (apk.name.contains(needle)) {
          return (url: apk.url, sizeBytes: apk.sizeBytes);
        }
      }
    }
    // Otherwise prefer arm64 -> universal -> first APK.
    for (final keyword in const ['arm64-v8a', 'arm64', 'universal']) {
      for (final apk in apks) {
        if (apk.name.contains(keyword)) {
          return (url: apk.url, sizeBytes: apk.sizeBytes);
        }
      }
    }
    return (url: apks.first.url, sizeBytes: apks.first.sizeBytes);
  }

  static String _normalizeSlug(String slug) {
    final trimmed = slug.trim();
    final parts = trimmed.split('/');
    if (parts.length == 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return trimmed;
    }
    return '90377Sednaaa/koma-reader';
  }
}

class _ParsedSemver {
  const _ParsedSemver({
    required this.major,
    required this.minor,
    required this.patch,
    required this.preRelease,
  });

  final int major;
  final int minor;
  final int patch;
  final List<String> preRelease;

  factory _ParsedSemver.parse(String input) {
    final dashIndex = input.indexOf('-');
    final corePart = dashIndex == -1 ? input : input.substring(0, dashIndex);
    final prePart = dashIndex == -1 ? '' : input.substring(dashIndex + 1);
    final nums = corePart.split('.');
    return _ParsedSemver(
      major: nums.isNotEmpty ? (int.tryParse(nums[0]) ?? 0) : 0,
      minor: nums.length > 1 ? (int.tryParse(nums[1]) ?? 0) : 0,
      patch: nums.length > 2 ? (int.tryParse(nums[2]) ?? 0) : 0,
      preRelease: prePart.isEmpty ? const [] : prePart.split('.'),
    );
  }
}
