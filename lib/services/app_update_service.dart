import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

/// Default GitHub `owner/repo` slug for update checks, release notes, and
/// issue links. Can be overridden at build time with:
/// `--dart-define=KOMA_GITHUB_REPO=90377Sednaaa/<your-repo>`
const String kDefaultGithubRepo = String.fromEnvironment(
  'KOMA_GITHUB_REPO',
  defaultValue: '90377Sednaaa/koma-reader',
);

/// Metadata for a published GitHub release.
class AppReleaseInfo {
  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.name,
    required this.body,
    required this.htmlUrl,
    this.downloadUrl,
    this.publishedAt,
  });

  final String tagName;
  final String version;
  final String name;
  final String body;
  final Uri htmlUrl;
  final Uri? downloadUrl;
  final DateTime? publishedAt;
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
    final dioClient = dio ??
        Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 12),
          receiveTimeout: const Duration(seconds: 12),
          sendTimeout: const Duration(seconds: 12),
        ));
    final ownsClient = dio == null;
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
      final downloadUrl = _pickPreferredApkUrl(decoded['assets']);

      final release = AppReleaseInfo(
        tagName: tagName,
        version: cleanVersion,
        name: name.isEmpty ? tagName : name,
        body: body,
        htmlUrl: htmlUrl,
        downloadUrl: downloadUrl,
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
    } finally {
      if (ownsClient) {
        dioClient.close();
      }
    }
  }

  static Uri? _pickPreferredApkUrl(dynamic rawAssets) {
    if (rawAssets is! List) return null;
    Uri? fallbackApk;
    for (final item in rawAssets) {
      if (item is! Map) continue;
      final name = (item['name'] as String? ?? '').toLowerCase();
      final urlStr = (item['browser_download_url'] as String? ?? '').trim();
      if (!name.endsWith('.apk') || urlStr.isEmpty) continue;
      final uri = Uri.tryParse(urlStr);
      if (uri == null) continue;
      if (name.contains('arm64')) return uri;
      fallbackApk ??= uri;
    }
    return fallbackApk;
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
