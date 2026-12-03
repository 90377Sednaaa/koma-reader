import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_update_service.dart';
import '../../services/app_version_service.dart';
import '../../services/crash_log_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/pressable.dart';

/// Screen displaying captured application crashes and runtime errors
/// with stack traces, timestamps, .txt diagnostics export, and clear actions.
class CrashLogsScreen extends StatefulWidget {
  const CrashLogsScreen({super.key});

  @override
  State<CrashLogsScreen> createState() => _CrashLogsScreenState();
}

class _CrashLogsScreenState extends State<CrashLogsScreen> {
  final Set<String> _expandedIds = {};

  bool _exporting = false;

  /// Writes ALL captured errors to a plain-text file and opens the system
  /// share sheet so the reader can save it to Files/Drive or send it on.
  /// A clipboard copy of a long diagnostic block is easy to lose; a file
  /// keeps every entry (deduplicated with occurrence counts) intact.
  Future<void> _exportTxt(BuildContext context) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    unawaited(HapticFeedback.mediumImpact());
    try {
      final service = CrashLogService.instance;
      final fileName = service.exportFileName();
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsString(service.exportFormatted(), flush: true);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'text/plain')],
          text: 'Koma crash and error diagnostics',
          subject: 'Koma diagnostics',
        ),
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Diagnostics exported: $fileName'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: context.komaColors.surfaceHigh,
          ),
        );
      }
      // Give the share target time to read the file before removing it.
      Future.delayed(const Duration(seconds: 30), () async {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      });
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not export diagnostics: $e'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: context.komaColors.surfaceHigh,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _confirmClear(BuildContext context) async {
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Clear crash logs?',
      content: Text(
        'This will permanently delete all captured errors and diagnostics from this device.',
        style: TextStyle(
          color: context.komaColors.textMuted,
          fontSize: 13.5,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            'Cancel',
            style: TextStyle(color: context.komaColors.textMuted),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text(
            'Clear',
            style: TextStyle(
              color: AppColors.danger,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );

    if (confirmed == true) {
      await CrashLogService.instance.clear();
      setState(() => _expandedIds.clear());
    }
  }

  Color _tagColor(String tag, KomaColors colors) {
    switch (tag.toLowerCase()) {
      case 'fluttererror':
      case 'uncaught':
        return const Color(0xFFFF5252);
      case 'mihonextension':
        return colors.primary;
      case 'search':
        return const Color(0xFFFFB300);
      default:
        return colors.secondary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            ListenableBuilder(
              listenable: CrashLogService.instance,
              builder: (context, _) {
                final logs = CrashLogService.instance.logs;
                final hasLogs = logs.isNotEmpty;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppTopBar(
                      title: 'Crash & Error Logs',
                      plainBack: true,
                      actions: [
                        if (hasLogs) ...[
                          IconButton(
                            icon: Icon(
                              _exporting
                                  ? Icons.hourglass_top_rounded
                                  : Icons.description_outlined,
                              size: 21,
                              color: colors.textPrimary,
                            ),
                            tooltip: 'Export all errors as a text file',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 38,
                              height: 38,
                            ),
                            onPressed: () => _exportTxt(context),
                          ),
                          const SizedBox(width: 2),
                          IconButton(
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 21,
                              color: AppColors.danger,
                            ),
                            tooltip: 'Clear crash logs',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 38,
                              height: 38,
                            ),
                            onPressed: () => _confirmClear(context),
                          ),
                        ],
                      ],
                    ),
                    if (hasLogs)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceHigh,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${logs.length} ${logs.length == 1 ? 'event' : 'events'} captured',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Tap an entry to inspect its stack trace',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
            Expanded(
              child: ListenableBuilder(
                listenable: CrashLogService.instance,
                builder: (context, _) {
                  final logs = CrashLogService.instance.logs;
                  if (logs.isEmpty) {
                    return _buildEmptyState(colors);
                  }

                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                    physics: const BouncingScrollPhysics(),
                    itemCount: logs.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final log = logs[index];
                      final isExpanded = _expandedIds.contains(log.id);
                      final tagColor = _tagColor(log.tag, colors);

                      return KomaGlassCard(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                setState(() {
                                  if (isExpanded) {
                                    _expandedIds.remove(log.id);
                                  } else {
                                    _expandedIds.add(log.id);
                                  }
                                });
                              },
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: tagColor.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: tagColor.withValues(alpha: 0.3),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Text(
                                      log.tag,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: tagColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (log.count > 1)
                                    Container(
                                      margin: const EdgeInsets.only(right: 8),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colors.textMuted
                                            .withValues(alpha: 0.16),
                                        borderRadius:
                                            BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        'x${log.count}',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: colors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  Expanded(
                                    child: Text(
                                      _formatTime(log.timestamp),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ),
                                  if (log.stackTrace != null &&
                                      log.stackTrace!.isNotEmpty)
                                    Icon(
                                      isExpanded
                                          ? Icons.keyboard_arrow_up_rounded
                                          : Icons.keyboard_arrow_down_rounded,
                                      size: 20,
                                      color: colors.textMuted,
                                    ),
                                ],
                              ),
                            ),
                            if (log.context != null && log.context!.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                log.context!,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: colors.textMuted,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            SelectableText(
                              log.message,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: colors.textPrimary,
                                fontFamily: 'monospace',
                              ),
                            ),
                            if (isExpanded &&
                                log.stackTrace != null &&
                                log.stackTrace!.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.4),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: context.komaHairline(
                                      Colors.white.withValues(alpha: 0.08),
                                    ),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'STACK TRACE',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.5,
                                            color: colors.textMuted,
                                          ),
                                        ),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            PressableScale(
                                              onTap: () {
                                                final snippet =
                                                    '[${log.tag}] ${log.message}\n${log.stackTrace ?? ''}';
                                                final url = AppUpdateService
                                                    .instance
                                                    .buildBugReportUrl(
                                                  appVersion: AppVersionService
                                                      .instance
                                                      .aboutVersionLabel,
                                                  crashLog: snippet,
                                                );
                                                unawaited(launchUrl(
                                                  url,
                                                  mode: LaunchMode
                                                      .externalApplication,
                                                ));
                                              },
                                              child: Text(
                                                'Report on GitHub',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: colors.primary,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 14),
                                            PressableScale(
                                              onTap: () {
                                                Clipboard.setData(ClipboardData(
                                                    text: log.stackTrace!));
                                                ScaffoldMessenger.of(context)
                                                    .showSnackBar(
                                                  SnackBar(
                                                    content: const Text(
                                                        'Stack trace copied'),
                                                    behavior: SnackBarBehavior
                                                        .floating,
                                                  ),
                                                );
                                              },
                                              child: Text(
                                                'Copy',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: colors.primary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    SelectableText(
                                      log.stackTrace!,
                                      style: TextStyle(
                                        fontSize: 11,
                                        height: 1.35,
                                        fontFamily: 'monospace',
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(KomaColors colors) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: colors.surfaceHigh,
                shape: BoxShape.circle,
                border: Border.all(
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.10),
                  ),
                  width: 1,
                ),
              ),
              child: Icon(
                Icons.check_circle_outline_rounded,
                size: 36,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'No crashes recorded',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Everything is running smoothly.\nErrors and failures will be captured here for inspection.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$m/$d $h:$min:$s';
  }
}
