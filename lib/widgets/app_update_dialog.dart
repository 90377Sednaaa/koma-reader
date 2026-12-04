import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_update_service.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'glass/glass.dart';

/// Shows the in-app update dialog with a summarized changelog and built-in
/// APK downloader + Android installer handoff.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppReleaseInfo release, {
  AppUpdateService? updateService,
  Future<bool> Function(Uri url)? launchExternalUrl,
  bool dismissOnLater = false,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AppUpdateDialog(
      release: release,
      updateService: updateService ?? AppUpdateService.instance,
      launchExternalUrl: launchExternalUrl,
      dismissOnLater: dismissOnLater,
    ),
  );
}

/// Shows the summarized changelog for the currently installed version in-app.
Future<void> showWhatsNewDialog(
  BuildContext context, {
  required String version,
  required AppReleaseInfo? release,
  required Uri fallbackUrl,
  Future<bool> Function(Uri url)? launchExternalUrl,
}) {
  final colors = context.komaColors;
  final cleanVersion = AppUpdateService.stripVersionDecorations(version);
  final bullets = release?.summarizedNotes ?? const <String>[];
  final dateLabel = release?.publishedAt != null
      ? DateFormat.yMMMd().format(release!.publishedAt!.toLocal())
      : null;

  return showKomaGlassDialog<void>(
    context: context,
    title: "What's new in v$cleanVersion",
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 340),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (dateLabel != null) ...[
              Text('Released $dateLabel', style: context.komaText.meta),
              const SizedBox(height: 10),
            ],
            if (bullets.isNotEmpty)
              _ChangelogBullets(bullets: bullets)
            else
              Text(
                'Release notes for v$cleanVersion are not available offline. '
                'You can view the full changelog on GitHub.',
                style: context.komaText.body.copyWith(color: colors.textMuted),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () async {
          final target = release?.htmlUrl ?? fallbackUrl;
          final launcher = launchExternalUrl;
          if (launcher != null) {
            await launcher(target);
          } else {
            await launchUrl(target, mode: LaunchMode.externalApplication);
          }
        },
        child: Text('GitHub', style: TextStyle(color: colors.textMuted)),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(),
        style: FilledButton.styleFrom(
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
        ),
        child: const Text('Done'),
      ),
    ],
  );
}

enum _UpdatePhase { idle, downloading, ready, needsPermission, error }

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({
    required this.release,
    required this.updateService,
    this.launchExternalUrl,
    this.dismissOnLater = false,
  });

  final AppReleaseInfo release;
  final AppUpdateService updateService;
  final Future<bool> Function(Uri url)? launchExternalUrl;
  final bool dismissOnLater;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.idle;
  int _receivedBytes = 0;
  int _totalBytes = -1;
  String? _downloadedPath;
  String? _errorMessage;
  CancelToken? _cancelToken;

  bool get _canDownloadInApp =>
      widget.release.downloadUrl != null &&
      (Platform.isAndroid || widget.launchExternalUrl == null);

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _openExternal(Uri url) async {
    final launcher = widget.launchExternalUrl;
    if (launcher != null) {
      await launcher(url);
    } else {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _startInAppUpdate() async {
    final downloadUrl = widget.release.downloadUrl;
    // If no APK asset is attached or a custom external launcher is injected on
    // non-Android platforms (e.g. desktop / widget tests), fall back cleanly.
    if (downloadUrl == null ||
        (!Platform.isAndroid && widget.launchExternalUrl != null)) {
      if (mounted) Navigator.of(context).pop();
      await _openExternal(downloadUrl ?? widget.release.htmlUrl);
      return;
    }

    final cancelToken = CancelToken();
    setState(() {
      _phase = _UpdatePhase.downloading;
      _receivedBytes = 0;
      _totalBytes = widget.release.downloadSizeBytes ?? -1;
      _errorMessage = null;
      _cancelToken = cancelToken;
    });

    try {
      final path = await widget.updateService.downloadApk(
        widget.release,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            if (total > 0) _totalBytes = total;
          });
        },
      );
      if (!mounted) return;
      _downloadedPath = path;
      await _launchInstaller(path);
    } on DioException catch (e) {
      if (!mounted) return;
      if (CancelToken.isCancel(e)) {
        setState(() {
          _phase = _UpdatePhase.idle;
          _cancelToken = null;
        });
        return;
      }
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = 'Download failed. Check your connection and try again.';
        _cancelToken = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = 'Could not download the update package.';
        _cancelToken = null;
      });
    }
  }

  Future<void> _launchInstaller(String path) async {
    final status = await widget.updateService.installApk(path);
    if (!mounted) return;
    switch (status) {
      case ApkInstallStatus.launched:
        setState(() {
          _phase = _UpdatePhase.ready;
          _errorMessage = null;
        });
      case ApkInstallStatus.needsPermission:
        setState(() {
          _phase = _UpdatePhase.needsPermission;
          _errorMessage = null;
        });
      case ApkInstallStatus.unsupported:
      case ApkInstallStatus.failed:
        setState(() {
          _phase = _UpdatePhase.error;
          _errorMessage =
              'Could not start the Android installer. You can open the release on GitHub instead.';
        });
    }
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final release = widget.release;
    final dateLabel = release.publishedAt != null
        ? DateFormat.yMMMd().format(release.publishedAt!.toLocal())
        : null;
    final sizeLabel = release.downloadSizeBytes != null &&
            release.downloadSizeBytes! > 0
        ? _formatBytes(release.downloadSizeBytes!)
        : null;
    final metaParts = [
      if (dateLabel != null) 'Released $dateLabel',
      ?sizeLabel,
    ];
    final bullets = release.summarizedNotes;

    final double? progress =
        _totalBytes > 0 ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0) : null;

    return KomaGlassDialog(
      title: 'Update available (${release.tagName})',
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 340),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (metaParts.isNotEmpty) ...[
                Text(metaParts.join(' · '), style: context.komaText.meta),
                const SizedBox(height: 10),
              ],
              if (bullets.isNotEmpty)
                _ChangelogBullets(bullets: bullets)
              else
                Text(
                  'Includes bug fixes and improvements.',
                  style: context.komaText.body.copyWith(color: colors.textMuted),
                ),
              if (_phase == _UpdatePhase.downloading) ...[
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 6,
                    backgroundColor: colors.surfaceHigh,
                    valueColor: AlwaysStoppedAnimation<Color>(colors.primary),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _totalBytes > 0
                      ? 'Downloading… ${_formatBytes(_receivedBytes)} / ${_formatBytes(_totalBytes)} (${((progress ?? 0) * 100).round()}%)'
                      : 'Downloading… ${_formatBytes(_receivedBytes)}',
                  style: context.komaText.meta,
                ),
              ],
              if (_phase == _UpdatePhase.needsPermission) ...[
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.security_rounded,
                      size: 15,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Allow Koma to install updates in Settings, then tap Install.',
                        style: context.komaText.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
              if (_phase == _UpdatePhase.ready) ...[
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      size: 15,
                      color: AppColors.success,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Update downloaded. Follow the system prompt to finish installing.',
                        style: context.komaText.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
              if (_phase == _UpdatePhase.error && _errorMessage != null) ...[
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      size: 15,
                      color: AppColors.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: context.komaText.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_phase == _UpdatePhase.downloading)
          TextButton(
            onPressed: () => _cancelToken?.cancel('User cancelled'),
            child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
          )
        else ...[
          TextButton(
            onPressed: () async {
              if (widget.dismissOnLater && _phase == _UpdatePhase.idle) {
                await widget.updateService.dismissVersion(release.tagName);
              }
              if (context.mounted) Navigator.of(context).pop();
            },
            child: Text(
              _phase == _UpdatePhase.ready ? 'Close' : 'Later',
              style: TextStyle(color: colors.textMuted),
            ),
          ),
          if (_phase == _UpdatePhase.error)
            TextButton(
              onPressed: () => _openExternal(release.htmlUrl),
              child: Text(
                'GitHub',
                style: TextStyle(color: colors.textMuted),
              ),
            ),
          FilledButton(
            onPressed: (_phase == _UpdatePhase.ready ||
                        _phase == _UpdatePhase.needsPermission) &&
                    _downloadedPath != null
                ? () => _launchInstaller(_downloadedPath!)
                : _startInAppUpdate,
            style: FilledButton.styleFrom(
              backgroundColor: colors.primary,
              foregroundColor: colors.onPrimary,
            ),
            child: Text(
              switch (_phase) {
                _UpdatePhase.ready ||
                _UpdatePhase.needsPermission =>
                  'Install',
                _UpdatePhase.error => 'Retry',
                _UpdatePhase.idle || _UpdatePhase.downloading =>
                  _canDownloadInApp ? 'Update now' : 'Download',
              },
            ),
          ),
        ],
      ],
    );
  }
}

class _ChangelogBullets extends StatelessWidget {
  const _ChangelogBullets({required this.bullets});

  final List<String> bullets;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < bullets.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  width: 4.5,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  bullets[i],
                  style: context.komaText.body.copyWith(
                    color: colors.textPrimary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
