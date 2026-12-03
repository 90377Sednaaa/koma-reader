import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_update_service.dart';
import '../../services/app_version_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/koma_vector_logo.dart';
import 'open_source_licenses_screen.dart';
import 'privacy_policy_screen.dart';

/// Mihon-inspired About screen with version info, GitHub release update check,
/// release notes link, open-source license attributions, and privacy policy.
class AboutScreen extends StatefulWidget {
  const AboutScreen({
    super.key,
    this.updateService,
    this.versionService,
    this.launchExternalUrl,
  });

  final AppUpdateService? updateService;
  final AppVersionService? versionService;
  final Future<bool> Function(Uri url)? launchExternalUrl;

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  bool _checkingUpdates = false;
  String? _updateSubtitle;

  AppUpdateService get _updateService =>
      widget.updateService ?? AppUpdateService.instance;

  AppVersionService get _versionService =>
      widget.versionService ?? AppVersionService.instance;

  Future<bool> _openUrl(Uri url) async {
    try {
      final launcher = widget.launchExternalUrl;
      if (launcher != null) {
        return await launcher(url);
      }
      return await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
  }

  Future<void> _copyVersion() async {
    unawaited(HapticFeedback.selectionClick());
    await Clipboard.setData(
      ClipboardData(text: 'Koma ${_versionService.aboutVersionLabel}'),
    );
    _showSnack('Copied version to clipboard');
  }

  Future<void> _checkForUpdates() async {
    if (_checkingUpdates) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _checkingUpdates = true;
      _updateSubtitle = 'Checking GitHub releases…';
    });

    final result = await _updateService.checkForUpdates(
      currentVersion: _versionService.version,
    );
    if (!mounted) return;

    switch (result.status) {
      case UpdateCheckStatus.updateAvailable:
        final release = result.release!;
        setState(() {
          _checkingUpdates = false;
          _updateSubtitle = 'Update available: ${release.tagName}';
        });
        await _showUpdateDialog(release);
      case UpdateCheckStatus.upToDate:
        setState(() {
          _checkingUpdates = false;
          _updateSubtitle = 'Up to date';
        });
        _showSnack("You're on the latest version (v${_versionService.version})");
      case UpdateCheckStatus.noReleasesYet:
        setState(() {
          _checkingUpdates = false;
          _updateSubtitle = 'No published releases yet';
        });
        _showSnack('No published releases found on GitHub yet');
      case UpdateCheckStatus.error:
        final msg = result.errorMessage ?? 'Could not check for updates';
        setState(() {
          _checkingUpdates = false;
          _updateSubtitle = msg;
        });
        _showSnack(msg);
    }
  }

  Future<void> _showUpdateDialog(AppReleaseInfo release) async {
    final colors = context.komaColors;
    final dateLabel = release.publishedAt != null
        ? DateFormat.yMMMd().format(release.publishedAt!.toLocal())
        : null;
    final notes = release.body.isNotEmpty
        ? release.body
        : 'A new release is available on GitHub.';

    await showKomaGlassDialog<void>(
      context: context,
      title: 'Update available (${release.tagName})',
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (dateLabel != null) ...[
                Text(
                  'Released $dateLabel',
                  style: context.komaText.meta,
                ),
                const SizedBox(height: 10),
              ],
              Text(
                notes,
                style: context.komaText.body.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Later',
            style: TextStyle(color: colors.textMuted),
          ),
        ),
        FilledButton(
          onPressed: () async {
            Navigator.of(context).pop();
            final target = release.downloadUrl ?? release.htmlUrl;
            final launched = await _openUrl(target);
            if (!launched) {
              _showSnack('Could not open release link');
            }
          },
          style: FilledButton.styleFrom(
            backgroundColor: colors.primary,
            foregroundColor: colors.onPrimary,
          ),
          child: Text(release.downloadUrl != null ? 'Download' : 'View release'),
        ),
      ],
    );
  }

  Future<void> _openWhatsNew() async {
    unawaited(HapticFeedback.selectionClick());
    final url = _updateService.releaseTagUrl(_versionService.version);
    final launched = await _openUrl(url);
    if (!launched) {
      _showSnack('Could not open GitHub release notes');
    }
  }

  Future<void> _openExternalLink(Uri url, String label) async {
    unawaited(HapticFeedback.selectionClick());
    final launched = await _openUrl(url);
    if (!launched) {
      _showSnack('Could not open $label');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final cleanVersion =
        AppUpdateService.stripVersionDecorations(_versionService.version);

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            const AppTopBar(
              title: 'About',
              plainBack: true,
              showDownloads: false,
            ),
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 30),
                      child: Center(
                        child: KomaVectorLogo(
                          width: 136,
                          showWordmark: true,
                        ),
                      ),
                    ),
                    Divider(
                      height: 1,
                      color: context.komaHairline(const Color(0x14FFFFFF)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                      child: KomaGlassCard(
                        child: Column(
                          children: [
                            _AboutRow(
                              title: 'Version',
                              subtitle: _versionService.aboutVersionLabel,
                              onTap: _copyVersion,
                            ),
                            const _AboutDivider(),
                            _AboutRow(
                              title: 'Check for updates',
                              subtitle: _updateSubtitle ??
                                  'Check GitHub for new releases',
                              trailing: _checkingUpdates
                                  ? KomaCircularProgressIndicator(
                                      size: 18,
                                      strokeWidth: 2,
                                      color: colors.primary,
                                    )
                                  : null,
                              onTap: _checkingUpdates ? null : _checkForUpdates,
                            ),
                            const _AboutDivider(),
                            _AboutRow(
                              title: "What's new",
                              subtitle: 'Release notes for v$cleanVersion',
                              onTap: _openWhatsNew,
                            ),
                            const _AboutDivider(),
                            _AboutRow(
                              title: 'Report a bug',
                              subtitle: 'Open a pre-filled GitHub issue',
                              onTap: () => _openExternalLink(
                                _updateService.buildBugReportUrl(
                                  appVersion: _versionService.aboutVersionLabel,
                                ),
                                'GitHub bug report',
                              ),
                            ),
                            const _AboutDivider(),
                            _AboutRow(
                              title: 'Open source licenses',
                              trailing: Icon(
                                Icons.chevron_right_rounded,
                                color: colors.textMuted,
                              ),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      const OpenSourceLicensesScreen(),
                                ),
                              ),
                            ),
                            const _AboutDivider(),
                            _AboutRow(
                              title: 'Privacy policy',
                              trailing: Icon(
                                Icons.chevron_right_rounded,
                                color: colors.textMuted,
                              ),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const PrivacyPolicyScreen(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'GitHub',
                          iconSize: 22,
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: () => _openExternalLink(
                            _updateService.repoUrl,
                            'GitHub repository',
                          ),
                          icon: CustomPaint(
                            size: const Size(22, 22),
                            painter: _GitHubMarkPainter(
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        IconButton(
                          tooltip: 'Releases',
                          iconSize: 22,
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          color: colors.textMuted,
                          onPressed: () => _openExternalLink(
                            _updateService.releasesUrl,
                            'GitHub releases',
                          ),
                          icon: const Icon(Icons.new_releases_outlined),
                        ),
                        const SizedBox(width: 12),
                        IconButton(
                          tooltip: 'Issues',
                          iconSize: 22,
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          color: colors.textMuted,
                          onPressed: () => _openExternalLink(
                            _updateService.buildBugReportUrl(
                              appVersion: _versionService.aboutVersionLabel,
                            ),
                            'GitHub issues',
                          ),
                          icon: const Icon(Icons.bug_report_outlined),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AboutRow extends StatelessWidget {
  const _AboutRow({
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
      minVerticalPadding: 10,
      title: Text(
        title,
        style: context.komaText.bodyStrong,
      ),
      subtitle: subtitle != null
          ? Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                subtitle!,
                style: context.komaText.bodySmall,
              ),
            )
          : null,
      trailing: trailing,
    );
  }
}

class _AboutDivider extends StatelessWidget {
  const _AboutDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      color: context.komaHairline(const Color(0x12FFFFFF)),
      height: 1,
      indent: 18,
      endIndent: 18,
    );
  }
}

/// Crisp vector GitHub mark scaled to the 24x24 viewport.
class _GitHubMarkPainter extends CustomPainter {
  const _GitHubMarkPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;
    canvas.save();
    canvas.scale(sx, sy);

    final path = Path()
      ..moveTo(12, 1.5)
      ..cubicTo(6.2, 1.5, 1.5, 6.2, 1.5, 12.0)
      ..cubicTo(1.5, 16.64, 4.51, 20.57, 8.68, 21.96)
      ..cubicTo(9.2, 22.05, 9.4, 21.74, 9.4, 21.46)
      ..cubicTo(9.4, 21.21, 9.39, 20.56, 9.39, 19.69)
      ..cubicTo(6.47, 20.32, 5.85, 18.28, 5.85, 18.28)
      ..cubicTo(5.37, 17.07, 4.68, 16.75, 4.68, 16.75)
      ..cubicTo(3.73, 16.1, 4.75, 16.11, 4.75, 16.11)
      ..cubicTo(5.81, 16.18, 6.37, 17.2, 6.37, 17.2)
      ..cubicTo(7.31, 18.81, 8.83, 18.35, 9.43, 18.08)
      ..cubicTo(9.52, 17.4, 9.8, 16.93, 10.1, 16.67)
      ..cubicTo(7.77, 16.4, 5.32, 15.5, 5.32, 11.48)
      ..cubicTo(5.32, 10.33, 5.73, 9.4, 6.4, 8.66)
      ..cubicTo(6.29, 8.4, 5.93, 7.33, 6.5, 5.89)
      ..cubicTo(6.5, 5.89, 7.38, 5.61, 9.39, 6.97)
      ..cubicTo(10.23, 6.74, 11.12, 6.62, 12.0, 6.62)
      ..cubicTo(12.88, 6.62, 13.77, 6.74, 14.61, 6.97)
      ..cubicTo(16.62, 5.61, 17.5, 5.89, 17.5, 5.89)
      ..cubicTo(18.07, 7.33, 17.71, 8.4, 17.6, 8.66)
      ..cubicTo(18.27, 9.4, 18.68, 10.33, 18.68, 11.48)
      ..cubicTo(18.68, 15.51, 16.22, 16.4, 13.89, 16.66)
      ..cubicTo(14.27, 16.99, 14.6, 17.63, 14.6, 18.62)
      ..cubicTo(14.6, 20.04, 14.59, 21.18, 14.59, 21.46)
      ..cubicTo(14.59, 21.74, 14.78, 22.06, 15.32, 21.96)
      ..cubicTo(19.49, 20.57, 22.5, 16.64, 22.5, 12.0)
      ..cubicTo(22.5, 6.2, 17.8, 1.5, 12, 1.5)
      ..close();

    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GitHubMarkPainter oldDelegate) =>
      oldDelegate.color != color;
}
