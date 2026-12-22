import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_update_service.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'glass/glass.dart';

/// Opens the full-screen in-app update page with grouped Markdown release notes,
/// built-in APK downloader + Android installer handoff, and a "Skip this
/// version" action.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppReleaseInfo release, {
  AppUpdateService? updateService,
  Future<bool> Function(Uri url)? launchExternalUrl,
  bool dismissOnLater = false,
}) {
  ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _AppUpdateScreen(
        release: release,
        updateService: updateService ?? AppUpdateService.instance,
        launchExternalUrl: launchExternalUrl,
        dismissOnLater: dismissOnLater,
      ),
    ),
  );
}

/// Opens the full-screen changelog for the currently installed version in-app.
Future<void> showWhatsNewDialog(
  BuildContext context, {
  required String version,
  required AppReleaseInfo? release,
  required Uri fallbackUrl,
  Future<bool> Function(Uri url)? launchExternalUrl,
}) {
  ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _WhatsNewScreen(
        version: version,
        release: release,
        fallbackUrl: fallbackUrl,
        launchExternalUrl: launchExternalUrl,
      ),
    ),
  );
}

class _WhatsNewScreen extends StatelessWidget {
  const _WhatsNewScreen({
    required this.version,
    required this.release,
    required this.fallbackUrl,
    this.launchExternalUrl,
  });

  final String version;
  final AppReleaseInfo? release;
  final Uri fallbackUrl;
  final Future<bool> Function(Uri url)? launchExternalUrl;

  Future<void> _openGitHub() async {
    final target = release?.htmlUrl ?? fallbackUrl;
    final launcher = launchExternalUrl;
    if (launcher != null) {
      await launcher(target);
    } else {
      await launchUrl(target, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final cleanVersion = AppUpdateService.stripVersionDecorations(version);
    final sections = release?.parsedSections ?? const <ReleaseNoteSection>[];
    final dateLabel = release?.publishedAt != null
        ? DateFormat.yMMMd().format(release!.publishedAt!.toLocal())
        : null;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.new_releases_outlined,
                      size: 32,
                      color: colors.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      "What's new in v$cleanVersion",
                      style: context.komaText.headline,
                    ),
                    if (dateLabel != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Released $dateLabel',
                        style: context.komaText.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 20),
                    if (sections.isNotEmpty)
                      _ReleaseNotesView(sections: sections)
                    else
                      Text(
                        'Release notes for v$cleanVersion are not available offline. '
                        'You can view the full changelog on GitHub.',
                        style: context.komaText.body
                            .copyWith(color: colors.textMuted),
                      ),
                    const SizedBox(height: 20),
                    _GitHubReleaseLink(onTap: _openGitHub),
                  ],
                ),
              ),
            ),
            _StickyFooter(
              child: SizedBox(
                width: double.infinity,
                height: 46,
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: colors.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    textStyle: KomaText.bodyStrong,
                  ),
                  child: const Text('Done'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _UpdatePhase { idle, downloading, ready, needsPermission, error }

class _AppUpdateScreen extends StatefulWidget {
  const _AppUpdateScreen({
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
  State<_AppUpdateScreen> createState() => _AppUpdateScreenState();
}

class _AppUpdateScreenState extends State<_AppUpdateScreen> {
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

  Future<void> _confirmSkipVersion() async {
    final colors = context.komaColors;
    final tag = widget.release.tagName;
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Skip $tag?',
      content: Text(
        'Koma will stay quiet about $tag until a newer release is published. '
        'You can still check for updates manually in About.',
        style: context.komaText.body.copyWith(color: colors.textMuted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: FilledButton.styleFrom(
            backgroundColor: colors.primary,
            foregroundColor: colors.onPrimary,
          ),
          child: const Text('Skip version'),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await widget.updateService.dismissVersion(tag);
    if (mounted) Navigator.of(context).pop();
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
    final sections = release.parsedSections;

    final double? progress =
        _totalBytes > 0 ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0) : null;

    return PopScope(
      canPop: _phase != _UpdatePhase.downloading,
      child: Scaffold(
        backgroundColor: colors.background,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.system_update_rounded,
                        size: 32,
                        color: colors.primary,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Update available (${release.tagName})',
                        style: context.komaText.headline,
                      ),
                      if (metaParts.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          metaParts.join(' · '),
                          style: context.komaText.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 20),
                      if (sections.isNotEmpty)
                        _ReleaseNotesView(sections: sections)
                      else
                        Text(
                          'Includes bug fixes and improvements.',
                          style: context.komaText.body
                              .copyWith(color: colors.textMuted),
                        ),
                      const SizedBox(height: 20),
                      _GitHubReleaseLink(
                        onTap: () => _openExternal(release.htmlUrl),
                      ),
                    ],
                  ),
                ),
              ),
              _StickyFooter(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_phase == _UpdatePhase.downloading) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 6,
                          backgroundColor: colors.surfaceHigh,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(colors.primary),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _totalBytes > 0
                            ? 'Downloading… ${_formatBytes(_receivedBytes)} / ${_formatBytes(_totalBytes)} (${((progress ?? 0) * 100).round()}%)'
                            : 'Downloading… ${_formatBytes(_receivedBytes)}',
                        style: context.komaText.meta,
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_phase == _UpdatePhase.needsPermission) ...[
                      _StatusNoticeRow(
                        icon: Icons.security_rounded,
                        color: AppColors.warning,
                        message:
                            'Allow Koma to install updates in Settings, then tap Install.',
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_phase == _UpdatePhase.ready) ...[
                      _StatusNoticeRow(
                        icon: Icons.check_circle_rounded,
                        color: AppColors.success,
                        message:
                            'Update downloaded. Follow the system prompt to finish installing.',
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_phase == _UpdatePhase.error &&
                        _errorMessage != null) ...[
                      _StatusNoticeRow(
                        icon: Icons.error_outline_rounded,
                        color: AppColors.danger,
                        message: _errorMessage!,
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_phase == _UpdatePhase.downloading)
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: OutlinedButton(
                          onPressed: () =>
                              _cancelToken?.cancel('User cancelled'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colors.textPrimary,
                            side: BorderSide(
                              color: context
                                  .komaHairline(const Color(0x26FFFFFF)),
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            textStyle: KomaText.bodyStrong,
                          ),
                          child: const Text('Cancel'),
                        ),
                      )
                    else ...[
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: FilledButton(
                          onPressed: (_phase == _UpdatePhase.ready ||
                                      _phase == _UpdatePhase.needsPermission) &&
                                  _downloadedPath != null
                              ? () => _launchInstaller(_downloadedPath!)
                              : _startInAppUpdate,
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.primary,
                            foregroundColor: colors.onPrimary,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            textStyle: KomaText.bodyStrong,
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
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          TextButton(
                            onPressed: () async {
                              if (widget.dismissOnLater &&
                                  _phase == _UpdatePhase.idle) {
                                await widget.updateService
                                    .dismissVersion(release.tagName);
                              }
                              if (context.mounted) Navigator.of(context).pop();
                            },
                            style: TextButton.styleFrom(
                              foregroundColor: colors.textMuted,
                              textStyle: KomaText.bodySmallStrong,
                            ),
                            child: Text(
                              _phase == _UpdatePhase.ready ? 'Close' : 'Later',
                            ),
                          ),
                          if (_phase == _UpdatePhase.idle) ...[
                            const SizedBox(width: 8),
                            TextButton(
                              key: const ValueKey('update_skip_version_button'),
                              onPressed: _confirmSkipVersion,
                              style: TextButton.styleFrom(
                                foregroundColor: colors.textMuted,
                                textStyle: KomaText.bodySmallStrong,
                              ),
                              child: const Text('Skip this version'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StickyFooter extends StatelessWidget {
  const _StickyFooter({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
      decoration: BoxDecoration(
        color: colors.background,
        border: Border(
          top: BorderSide(
            color: context.komaHairline(const Color(0x14FFFFFF)),
          ),
        ),
      ),
      child: child,
    );
  }
}

class _StatusNoticeRow extends StatelessWidget {
  const _StatusNoticeRow({
    required this.icon,
    required this.color,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(message, style: context.komaText.bodySmall),
        ),
      ],
    );
  }
}

class _GitHubReleaseLink extends StatelessWidget {
  const _GitHubReleaseLink({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.open_in_new_rounded, size: 16, color: colors.primary),
            const SizedBox(width: 6),
            Text(
              'GitHub',
              style: context.komaText.bodySmallStrong
                  .copyWith(color: colors.primary),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReleaseNotesView extends StatelessWidget {
  const _ReleaseNotesView({required this.sections});

  final List<ReleaseNoteSection> sections;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var s = 0; s < sections.length; s++) ...[
          if (s > 0) const SizedBox(height: 18),
          if (sections[s].heading != null) ...[
            Text(
              sections[s].heading!,
              style: context.komaText.subtitle,
            ),
            const SizedBox(height: 8),
          ],
          for (var i = 0; i < sections[s].items.length; i++) ...[
            if (i > 0) const SizedBox(height: 7),
            _ReleaseNoteBulletRow(
              item: sections[s].items[i],
              dotColor: sections[s].items[i].indentLevel > 0
                  ? colors.textMuted
                  : colors.primary,
            ),
          ],
        ],
      ],
    );
  }
}

class _ReleaseNoteBulletRow extends StatelessWidget {
  const _ReleaseNoteBulletRow({
    required this.item,
    required this.dotColor,
  });

  final ReleaseNoteItem item;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    final isNested = item.indentLevel > 0;
    return Padding(
      padding: EdgeInsets.only(left: isNested ? 18 : 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Container(
              width: isNested ? 4.0 : 5.0,
              height: isNested ? 4.0 : 5.0,
              decoration: BoxDecoration(
                color: isNested ? Colors.transparent : dotColor,
                border: isNested ? Border.all(color: dotColor, width: 1.2) : null,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _InlineMarkdownText(markdown: item.markdown),
          ),
        ],
      ),
    );
  }
}

/// Renders lightweight inline Markdown (`**bold**` and `` `code` ``) without
/// external package dependencies. Falls back to plain [Text] when no inline
/// markers are present.
class _InlineMarkdownText extends StatelessWidget {
  const _InlineMarkdownText({required this.markdown});

  final String markdown;

  static final RegExp _tokenPattern = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final baseStyle = context.komaText.body.copyWith(
      color: colors.textPrimary,
      height: 1.4,
    );

    if (!markdown.contains('**') && !markdown.contains('`')) {
      return Text(markdown, style: baseStyle);
    }

    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _tokenPattern.allMatches(markdown)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: markdown.substring(cursor, match.start)));
      }
      final boldText = match.group(1);
      final codeText = match.group(2);
      if (boldText != null) {
        spans.add(
          TextSpan(
            text: boldText,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        );
      } else if (codeText != null) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: colors.surfaceHigh,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                codeText,
                style: context.komaText.label.copyWith(
                  fontFamily: 'monospace',
                  color: colors.textPrimary,
                ),
              ),
            ),
          ),
        );
      }
      cursor = match.end;
    }
    if (cursor < markdown.length) {
      spans.add(TextSpan(text: markdown.substring(cursor)));
    }

    return Text.rich(TextSpan(style: baseStyle, children: spans));
  }
}
