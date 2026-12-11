import 'package:package_info_plus/package_info_plus.dart';

/// Dynamic version service that resolves the app's version and build number
/// directly from platform metadata (backed by pubspec.yaml).
class AppVersionService {
  AppVersionService._();
  static final AppVersionService instance = AppVersionService._();

  // Fallback used when the platform channel is unavailable (tests, first
  // frame before `init()` resolves). Keep these in sync with `version:` in
  // pubspec.yaml - profile_about_test asserts they match.
  String _version = '1.0.12';
  String _buildNumber = '15';

  /// Optional build timestamp embedded via `--dart-define=KOMA_BUILD_TIME=...`.
  static const String _buildTimeDefine = String.fromEnvironment('KOMA_BUILD_TIME');

  /// Semantic version string (e.g. "2.0.0") read directly from pubspec.yaml.
  String get version => _version;

  /// Build number (e.g. "105") read directly from pubspec.yaml.
  String get buildNumber => _buildNumber;

  /// Optional build timestamp string when supplied via dart-define.
  String? get buildTime =>
      _buildTimeDefine.trim().isEmpty ? null : _buildTimeDefine.trim();

  /// User-facing release display string shown in Profile (e.g. "2.0.0 - Stable").
  String get displayVersion {
    if (_version.contains('Stable') || _version.contains('Beta')) {
      return _version;
    }
    return '$_version - Stable';
  }

  /// Compact Mihon-style version line for the About screen
  /// (e.g. "Stable v2.11.2 (144)").
  String get aboutVersionLabel {
    final cleanVersion = _version
        .replaceAll(' - Stable', '')
        .replaceAll(' - Beta', '')
        .trim();
    final time = buildTime;
    if (time != null) {
      return 'Stable v$cleanVersion ($_buildNumber • $time)';
    }
    return 'Stable v$cleanVersion ($_buildNumber)';
  }

  /// Initializes version information asynchronously on app boot.
  Future<void> init() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.isNotEmpty) {
        _version = info.version;
      }
      if (info.buildNumber.isNotEmpty) {
        _buildNumber = info.buildNumber;
      }
    } catch (_) {
      // Non-fatal: keeps bundled fallback if platform channel unavailable in tests.
    }
  }
}
