import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/services/app_update_service.dart';

Dio _mockDio(
  void Function(RequestOptions options, RequestInterceptorHandler handler) onRequest,
) {
  final dio = Dio();
  dio.interceptors.add(InterceptorsWrapper(onRequest: onRequest));
  return dio;
}

void main() {
  group('AppUpdateService.compareSemver', () {
    test('detects newer major, minor, and patch versions', () {
      expect(AppUpdateService.compareSemver('v3.0.0', '2.11.2'), greaterThan(0));
      expect(AppUpdateService.compareSemver('v2.12.0', '2.11.2'), greaterThan(0));
      expect(AppUpdateService.compareSemver('2.11.3', '2.11.2'), greaterThan(0));
    });

    test('treats decorated equal versions as identical', () {
      expect(AppUpdateService.compareSemver('v2.11.2', '2.11.2 - Stable'), 0);
      expect(AppUpdateService.compareSemver('2.11.2+144', 'v2.11.2'), 0);
    });

    test('detects older versions and prerelease ordering', () {
      expect(AppUpdateService.compareSemver('v2.10.9', '2.11.2'), lessThan(0));
      expect(AppUpdateService.compareSemver('v2.11.2-beta.1', '2.11.2'), lessThan(0));
      expect(AppUpdateService.compareSemver('v2.11.2', '2.11.2-beta.1'), greaterThan(0));
    });
  });

  group('AppUpdateService URL helpers', () {
    test('builds repository, releases, issues, and tag URLs', () {
      final service = AppUpdateService(repoSlug: '90377Sednaaa/koma-oss');
      expect(service.repoUrl.toString(), 'https://github.com/90377Sednaaa/koma-oss');
      expect(
        service.releasesUrl.toString(),
        'https://github.com/90377Sednaaa/koma-oss/releases',
      );
      expect(
        service.issuesUrl.toString(),
        'https://github.com/90377Sednaaa/koma-oss/issues',
      );
      expect(
        service.releaseTagUrl('2.11.2 - Stable').toString(),
        'https://github.com/90377Sednaaa/koma-oss/releases/tag/v2.11.2',
      );
      final bugUrl = service.buildBugReportUrl(
        appVersion: '1.0.0 - Stable',
        deviceInfo: 'Pixel 9 / Android 15',
        crashLog: 'Null check operator',
      );
      expect(bugUrl.toString(), startsWith('https://github.com/90377Sednaaa/koma-oss/issues/new'));
      expect(bugUrl.queryParameters['template'], 'bug_report.yml');
      expect(bugUrl.queryParameters['version'], '1.0.0 - Stable');
      expect(bugUrl.queryParameters['device'], 'Pixel 9 / Android 15');
      expect(bugUrl.queryParameters['logs'], 'Null check operator');
    });
  });

  group('AppUpdateService.checkForUpdates', () {
    test('returns updateAvailable and prefers arm64 apk asset', () async {
      final dio = _mockDio((options, handler) {
        expect(
          options.uri.toString(),
          'https://api.github.com/repos/90377Sednaaa/koma-reader/releases/latest',
        );
        handler.resolve(Response<dynamic>(
          requestOptions: options,
          statusCode: 200,
          data: {
            'tag_name': 'v2.12.0',
            'name': 'Koma v2.12.0',
            'body': '## Highlights\n- Mihon-style About screen',
            'html_url': 'https://github.com/90377Sednaaa/koma-reader/releases/tag/v2.12.0',
            'published_at': '2026-11-28T02:00:00Z',
            'assets': [
              {
                'name': 'app-armeabi-v7a-release.apk',
                'browser_download_url':
                    'https://github.com/90377Sednaaa/koma-reader/releases/download/v2.12.0/app-armeabi-v7a-release.apk',
              },
              {
                'name': 'app-arm64-v8a-release.apk',
                'browser_download_url':
                    'https://github.com/90377Sednaaa/koma-reader/releases/download/v2.12.0/app-arm64-v8a-release.apk',
              },
            ],
          },
        ));
      });

      final service = AppUpdateService(dio: dio);
      final result = await service.checkForUpdates(currentVersion: '2.11.2');

      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.release, isNotNull);
      expect(result.release!.tagName, 'v2.12.0');
      expect(result.release!.version, '2.12.0');
      expect(result.release!.body, contains('Mihon-style About screen'));
      expect(
        result.release!.downloadUrl.toString(),
        contains('arm64-v8a-release.apk'),
      );
    });

    test('returns upToDate when remote release matches current version', () async {
      final dio = _mockDio((options, handler) {
        handler.resolve(Response<dynamic>(
          requestOptions: options,
          statusCode: 200,
          data: {
            'tag_name': 'v2.11.2',
            'html_url': 'https://github.com/90377Sednaaa/koma/releases/tag/v2.11.2',
            'body': 'Current release',
          },
        ));
      });

      final service = AppUpdateService(dio: dio);
      final result = await service.checkForUpdates(currentVersion: '2.11.2');

      expect(result.status, UpdateCheckStatus.upToDate);
      expect(result.release?.tagName, 'v2.11.2');
    });

    test('returns noReleasesYet on HTTP 404', () async {
      final dio = _mockDio((options, handler) {
        handler.resolve(Response<dynamic>(
          requestOptions: options,
          statusCode: 404,
          data: 'Not Found',
        ));
      });
      final service = AppUpdateService(dio: dio);
      final result = await service.checkForUpdates(currentVersion: '2.11.2');

      expect(result.status, UpdateCheckStatus.noReleasesYet);
    });

    test('returns error on HTTP 403 rate limit or socket failure', () async {
      final rateLimitDio = _mockDio((options, handler) {
        handler.resolve(Response<dynamic>(
          requestOptions: options,
          statusCode: 403,
          data: 'Rate limit',
        ));
      });
      final rateResult = await AppUpdateService(dio: rateLimitDio)
          .checkForUpdates(currentVersion: '2.11.2');
      expect(rateResult.status, UpdateCheckStatus.error);
      expect(rateResult.errorMessage, isNotEmpty);

      final offlineDio = _mockDio((options, handler) {
        handler.reject(DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          error: const SocketException('No internet'),
        ));
      });
      final offlineResult = await AppUpdateService(dio: offlineDio)
          .checkForUpdates(currentVersion: '2.11.2');
      expect(offlineResult.status, UpdateCheckStatus.error);
      expect(offlineResult.errorMessage, isNotEmpty);
    });
  });
}
