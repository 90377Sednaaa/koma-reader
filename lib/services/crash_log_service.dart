import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Single captured crash or runtime error event.
class CrashLogEntry {
  const CrashLogEntry({
    required this.id,
    required this.timestamp,
    required this.tag,
    required this.message,
    this.stackTrace,
    this.context,
    this.count = 1,
    this.lastSeen,
  });

  final String id;
  final DateTime timestamp;
  final String tag;
  final String message;
  final String? stackTrace;
  final String? context;

  /// How many times this exact error was seen in one burst. Keeps a noisy
  /// framework error from burying everything else in the diagnostics file.
  final int count;

  /// When the most recent occurrence landed, or null for a single event.
  final DateTime? lastSeen;

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp.millisecondsSinceEpoch,
        'tag': tag,
        'message': message,
        'stackTrace': stackTrace,
        'context': context,
        'count': count,
        'lastSeen': lastSeen?.millisecondsSinceEpoch,
      };

  factory CrashLogEntry.fromJson(Map<String, dynamic> json) {
    final tsRaw = json['timestamp'];
    final ts = tsRaw is num
        ? DateTime.fromMillisecondsSinceEpoch(tsRaw.toInt())
        : DateTime.now();
    final lastRaw = json['lastSeen'];

    return CrashLogEntry(
      id: json['id']?.toString() ?? '',
      timestamp: ts,
      tag: json['tag']?.toString() ?? 'Error',
      message: json['message']?.toString() ?? '',
      stackTrace: json['stackTrace']?.toString(),
      context: json['context']?.toString(),
      count: (json['count'] as num?)?.toInt().clamp(1, 1 << 31) ?? 1,
      lastSeen: lastRaw is num
          ? DateTime.fromMillisecondsSinceEpoch(lastRaw.toInt())
          : null,
    );
  }
}

/// Service that intercepts, logs, and persists runtime errors,
/// Flutter framework exceptions, and native extension channel failures.
class CrashLogService extends ChangeNotifier {
  CrashLogService({SharedPreferences? prefs}) {
    _prefs = prefs;
  }

  static CrashLogService instance = CrashLogService();

  static const String prefKey = 'koma_crash_logs_v1';
  static const int maxLogs = 100;

  /// Identical errors inside this window collapse into one entry with an
  /// occurrence count instead of flooding the log (and the exported file).
  static const Duration dedupeWindow = Duration(minutes: 30);

  /// Framework/plugin teardown noise with no actionable signal. Keeping it
  /// out is what makes the remaining errors worth reading.
  static bool isKnownBenign(
    Object error, {
    String tag = 'Error',
    String? context,
  }) {
    final text = error.toString();
    if (tag == 'FlutterError' &&
        text.contains('MissingPluginException') &&
        (text.contains('de-activating platform stream') ||
            (context?.contains('de-activating platform stream') ?? false))) {
      return true;
    }
    return false;
  }

  SharedPreferences? _prefs;
  final List<CrashLogEntry> _logs = [];

  List<CrashLogEntry> get logs => List.unmodifiable(_logs);

  String get summaryText {
    if (_logs.isEmpty) return 'No errors logged';
    if (_logs.length == 1) return '1 error logged';
    return '${_logs.length} errors logged';
  }

  Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
    final rawList = _prefs?.getStringList(prefKey) ?? const [];
    _logs.clear();
    for (final raw in rawList) {
      try {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        _logs.add(CrashLogEntry.fromJson(map));
      } catch (_) {}
    }
    // Sort newest first
    _logs.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    notifyListeners();
  }

  void recordError(
    Object error,
    StackTrace? stack, {
    String tag = 'Error',
    String? context,
  }) {
    if (isKnownBenign(error, tag: tag, context: context)) return;

    final message = error.toString();
    final now = DateTime.now();

    // Collapse a burst of the SAME error into one row. Without this a
    // single framework error rebuilding 30 frames in a second produces 30
    // identical stack traces and hides every other problem.
    for (var i = 0; i < _logs.length; i++) {
      final existing = _logs[i];
      if (existing.tag != tag || existing.message != message) continue;
      final last = existing.lastSeen ?? existing.timestamp;
      if (now.difference(last).abs() > dedupeWindow) continue;
      final merged = CrashLogEntry(
        id: existing.id,
        timestamp: existing.timestamp,
        tag: existing.tag,
        message: existing.message,
        stackTrace: stack?.toString() ?? existing.stackTrace,
        context: existing.context ?? context,
        count: existing.count + 1,
        lastSeen: now,
      );
      _logs.removeAt(i);
      _logs.insert(0, merged);
      _persist();
      notifyListeners();
      return;
    }

    final entry = CrashLogEntry(
      id: '${now.millisecondsSinceEpoch}_${_logs.length}',
      timestamp: now,
      tag: tag,
      message: message,
      stackTrace: stack?.toString(),
      context: context,
    );

    _logs.insert(0, entry);
    if (_logs.length > maxLogs) {
      _logs.removeRange(maxLogs, _logs.length);
    }

    _persist();
    notifyListeners();
  }

  /// Records a non-fatal persistence, sync, or background-task failure as a
  /// deduplicated breadcrumb so silent fallbacks remain diagnosable in Crash
  /// & Error Logs without disrupting the user flow.
  void recordSoftError(
    Object error, {
    StackTrace? stack,
    required String context,
    String tag = 'SoftError',
  }) {
    if (kDebugMode) {
      debugPrint('[$tag] $context: $error');
    }
    recordError(error, stack, tag: tag, context: context);
  }

  void recordFlutterError(FlutterErrorDetails details) {
    final contextDesc = details.context?.toDescription();
    final library = details.library;
    final ctx = [
      if (library != null && library.isNotEmpty) 'lib: $library',
      if (contextDesc != null && contextDesc.isNotEmpty) contextDesc,
    ].join(' • ');

    recordError(
      details.exception,
      details.stack,
      tag: 'FlutterError',
      context: ctx.isNotEmpty ? ctx : null,
    );
  }

  Future<void> clear() async {
    _logs.clear();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.remove(prefKey);
    notifyListeners();
  }

  void _persist() {
    unawaited(flush());
  }

  /// Flushes current error logs to persistent storage.
  Future<void> flush() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      final encoded = _logs.map((e) => jsonEncode(e.toJson())).toList();
      await _prefs?.setStringList(prefKey, encoded);
    } catch (_) {}
  }

  /// Stable, unique file name for a diagnostics export.
  String exportFileName([DateTime? at]) {
    final t = at ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'koma-errors-${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.txt';
  }

  static final RegExp _bearerRe = RegExp(
    r'(Authorization\s*[:=]\s*Bearer\s+)[^\s,;"]+',
    caseSensitive: false,
  );
  static final RegExp _cookieHeaderRe = RegExp(
    r'((?:Set-)?Cookie\s*[:=]\s*)[^\r\n]+',
    caseSensitive: false,
  );
  static final RegExp _secretParamRe = RegExp(
    r'''((?:access_token|refresh_token|id_token|api_?key|token|secret|password|session(?:_id)?|cf_clearance)\s*[=:]\s*)[^\s&;,;"']+''',
    caseSensitive: false,
  );
  static final RegExp _jwtRe = RegExp(
    r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b',
  );
  static final RegExp _urlRe = RegExp(
    r'''https?://([^\s/"'<>?#]+)[^\s"'<>]*''',
  );
  static final RegExp _devicePathRe = RegExp(
    r'''(?:/data/user/\d+/|/storage/emulated/\d+/|/Users/|C:\\Users\\)[^\s"':)]+''',
  );

  /// Scrubs bearer tokens, cookies, JWTs, secret query/header parameters,
  /// URL paths/queries, and local device paths while preserving `package:koma/`
  /// Dart frame locations.
  static String redactSensitive(String input) {
    return input
        .replaceAllMapped(_bearerRe, (m) => '${m[1]}[redacted]')
        .replaceAllMapped(_cookieHeaderRe, (m) => '${m[1]}[redacted]')
        .replaceAllMapped(_jwtRe, (_) => '[jwt]')
        .replaceAllMapped(_secretParamRe, (m) => '${m[1]}[redacted]')
        .replaceAllMapped(_urlRe, (m) => 'https://${m[1]}/[redacted]')
        .replaceAll(_devicePathRe, '[path]');
  }

  String exportFormatted({bool redact = true}) {
    if (_logs.isEmpty) {
      return '=== KOMA CRASH & ERROR LOGS ===\nNo errors logged.';
    }

    String clean(String value) => redact ? redactSensitive(value) : value;

    final buffer = StringBuffer();
    buffer.writeln('=== KOMA CRASH & ERROR LOGS ===');
    buffer.writeln('Generated: ${DateTime.now().toIso8601String()}');
    buffer.writeln('Distinct errors: ${_logs.length}');
    buffer.writeln(
        'Total occurrences: ${_logs.fold<int>(0, (n, e) => n + e.count)}\n');

    for (var i = 0; i < _logs.length; i++) {
      final log = _logs[i];
      buffer.writeln('----------------------------------------');
      buffer.writeln('#${i + 1} [${log.tag}] ${log.timestamp.toIso8601String()}');
      if (log.count > 1) {
        buffer.writeln('Occurrences: ${log.count}');
        buffer.writeln(
            'Last seen: ${(log.lastSeen ?? log.timestamp).toIso8601String()}');
      }
      if (log.context != null && log.context!.isNotEmpty) {
        buffer.writeln('Context: ${clean(log.context!)}');
      }
      buffer.writeln('Message: ${clean(log.message)}');
      if (log.stackTrace != null && log.stackTrace!.isNotEmpty) {
        buffer.writeln('Stack Trace:\n${clean(log.stackTrace!)}');
      }
      buffer.writeln();
    }

    return buffer.toString();
  }
}
