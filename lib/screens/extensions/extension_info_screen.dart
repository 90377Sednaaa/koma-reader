import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/catalog_provider.dart';
import '../../services/koma_image_caches.dart';
import '../../services/mihon/cloudflare_clearance.dart';
import '../../services/mihon/mihon_extension_model.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/pressable.dart';
import '../detail/series_webview_screen.dart';
import 'extension_preferences_sheet.dart';

/// Full-screen extension information and management view matching Mihon UX.
/// Allows viewing package diagnostics, toggling per-extension incognito mode,
/// enabling/disabling individual sources, clearing cookies, and uninstalling.
class ExtensionInfoScreen extends StatefulWidget {
  final MihonExtension extension;
  final MihonExtensionService? service;

  const ExtensionInfoScreen({
    super.key,
    required this.extension,
    this.service,
  });

  @override
  State<ExtensionInfoScreen> createState() => _ExtensionInfoScreenState();
}

class _ExtensionInfoScreenState extends State<ExtensionInfoScreen> {
  late final MihonExtensionService _service;
  late MihonExtension _ext;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? MihonExtensionService.instance;
    _ext = widget.extension;
    _service.addListener(_onServiceChanged);
    if (_ext.repoName == null || _ext.repoName!.trim().isEmpty) {
      unawaited(_service.refreshMissingRepoMetadata());
    }
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final updated = _service.installed.firstWhere(
      (e) => e.pkg == _ext.pkg,
      orElse: () => _ext,
    );
    setState(() => _ext = updated);
  }

  Future<void> _clearCookies() async {
    unawaited(HapticFeedback.lightImpact());
    final urls = _ext.sources
        .map((s) => s.baseUrl.trim())
        .where((u) => u.isNotEmpty)
        .toSet()
        .toList();
    final ok = await _service.clearCookies(urls);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Cookies cleared for ${_ext.displayName}'
              : 'Could not clear cookies for ${_ext.displayName}',
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openInWebView(String url, {String? sourceId}) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (trimmed.isEmpty || uri == null || !uri.hasScheme) return;

    MihonSourceAdapter? adapter;
    if (sourceId != null && sourceId.isNotEmpty) {
      try {
        final found = context.read<CatalogProvider>().sourceFor('mihon_$sourceId');
        if (found is MihonSourceAdapter) adapter = found;
      } catch (_) {}
    }

    final userAgent = await adapter?.resolvedUserAgent();
    final previous = clearanceFromCookieHeader(
      await _service.getCookieHeader(trimmed),
    );
    if (!mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SeriesWebViewScreen(
          title: _ext.displayName,
          url: uri,
          userAgent: userAgent,
        ),
      ),
    );
    if (!mounted) return;

    final finalized = await _service.finalizeWebViewSolve(
      trimmed,
      previousClearance: previous,
      userAgent: userAgent,
    );
    if (finalized) {
      await _service.flushCookies();
      await adapter?.refreshImageHeadersAfterSolve(trimmed);
    }
  }

  Future<void> _confirmUninstall() async {
    final colors = context.komaColors;
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Uninstall extension?',
      content: Text(
        'Are you sure you want to uninstall ${_ext.displayName}? Any downloaded sources from this extension will no longer load.',
        style: TextStyle(color: colors.textMuted, fontSize: 13.5),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          child: const Text('Uninstall'),
        ),
      ],
    );

    if (confirmed == true && mounted) {
      final removed = await _service.uninstall(_ext.pkg);
      if (!mounted) return;
      if (!removed) {
        // The host refused or failed: stay here and say why, instead of
        // popping as if the package were gone.
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _service.lastUninstallError ??
                  'Could not uninstall ${_ext.displayName}. Try again.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
      Navigator.of(context).pop(true);
    }
  }

  void _showAppInfoDialog() {
    final colors = context.komaColors;
    final pinnedRepo = _service.pinnedRepoOriginFor(_ext.pkg);
    final signature = _service.signatureFor(_ext.pkg);
    showKomaGlassDialog<void>(
      context: context,
      title: 'Package Diagnostics',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _diagnosticRow('Name', _ext.displayName, colors),
          _diagnosticRow('Package', _ext.pkg, colors),
          _diagnosticRow('Version', _ext.versionName, colors),
          _diagnosticRow('Version Code', '${_ext.versionCode}', colors),
          if (_ext.apkSize != null && _ext.apkSize! > 0)
            _diagnosticRow('APK Size', _formatBytes(_ext.apkSize!), colors),
          _diagnosticRow('Sources Included', '${_ext.sources.length}', colors),
          if (_ext.extensionLib.isNotEmpty)
            _diagnosticRow('Extension API', _ext.extensionLib, colors),
          if (pinnedRepo != null && pinnedRepo.isNotEmpty)
            _diagnosticRow('Pinned Repo', pinnedRepo, colors),
          if (signature != null && signature.isNotEmpty)
            _diagnosticRow(
              'Signing SHA-256',
              signature.length > 20
                  ? '${signature.substring(0, 16)}…${signature.substring(signature.length - 8)}'
                  : signature,
              colors,
            ),
          if (_ext.sourcesError != null)
            _diagnosticRow('Load Error', _ext.sourcesError!, colors),
          _diagnosticRow('NSFW Rating', _ext.isMixed ? 'Mixed' : (_ext.isNsfw ? '18+ Adult' : 'Safe for All'), colors),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Future<void> _updateExtension() async {
    final apk = _ext.apk;
    if (apk == null || apk.isEmpty) return;
    unawaited(HapticFeedback.lightImpact());
    final ok = await _service.installFromUrl(apk, _ext.pkg);
    if (!mounted) return;
    if (!ok && _service.lastInstallCancelled) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Updated ${_ext.displayName}'
              : 'Update failed: ${_service.lastInstallError ?? 'Unknown error'}',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _diagnosticRow(String label, String value, KomaColors colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 105,
            child: Text(
              label,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: colors.textMuted),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(fontSize: 12.5, color: colors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isIncognito = _service.isExtensionIncognito(_ext.pkg);
    final firstSource = _ext.sources.firstWhere(
      (s) => s.baseUrl.isNotEmpty,
      orElse: () => const MihonSourceInfo(id: '', name: '', baseUrl: ''),
    );
    final firstSourceUrl = firstSource.baseUrl;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            AppTopBar(
              title: 'Extension info',
              plainBack: true,
              actions: [
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert_rounded, size: 22),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: colors.surfaceHigh.withValues(alpha: 0.3)),
                  ),
                  color: colors.surfaceHigh,
                  onSelected: (value) {
                    if (value == 'clear_cookies') {
                      _clearCookies();
                    } else if (value == 'webview' && firstSourceUrl.isNotEmpty) {
                      _openInWebView(
                        firstSourceUrl,
                        sourceId: firstSource.id.isNotEmpty ? firstSource.id : null,
                      );
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem<String>(
                      value: 'clear_cookies',
                      child: Row(
                        children: [
                          Icon(Icons.cookie_outlined, size: 19),
                          SizedBox(width: 12),
                          Text('Clear cookies'),
                        ],
                      ),
                    ),
                    if (firstSourceUrl.isNotEmpty)
                      const PopupMenuItem<String>(
                        value: 'webview',
                        child: Row(
                          children: [
                            Icon(Icons.open_in_new_rounded, size: 19),
                            SizedBox(width: 12),
                            Text('Open in WebView'),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 36),
                child: Column(
                  children: [
                    // Large Centered Extension Icon
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        color: colors.surface.withValues(alpha: 0.8),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: colors.surfaceHigh.withValues(alpha: 0.3)),
                      ),
                      padding: const EdgeInsets.all(8),
                      child: _buildLargeIcon(colors),
                    ),
                    const SizedBox(height: 16),

                    // Extension Title
                    Text(
                      _ext.displayName,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 4),

                    // Package Identifier
                    SelectableText(
                      _ext.pkg,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: colors.textMuted),
                    ),
                    const SizedBox(height: 6),

                    // Repository Attribution
                    Text(
                      _service.repoLabelForExtension(_ext),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(height: 22),

                    // Metadata Triple Row
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                      decoration: BoxDecoration(
                        color: colors.surface.withValues(alpha: 0.8),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: colors.surfaceHigh.withValues(alpha: 0.2)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _buildStatColumn(_ext.versionName, 'Version', colors),
                          _buildDivider(colors),
                          _buildStatColumn(_ext.lang.toUpperCase(), 'Language', colors),
                          _buildDivider(colors),
                          _buildWarningStatColumn(colors),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Quick Action Buttons
                    Row(
                      children: [
                        Expanded(
                          child: PressableScale(
                            onTap: _confirmUninstall,
                            child: Container(
                              height: 46,
                              decoration: BoxDecoration(
                                color: colors.surface.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: colors.surfaceHigh.withValues(alpha: 0.4),
                                ),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                'Uninstall',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: PressableScale(
                            onTap: _showAppInfoDialog,
                            child: Container(
                              height: 46,
                              decoration: BoxDecoration(
                                color: colors.primary,
                                borderRadius: BorderRadius.circular(24),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                'App info',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: colors.onPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_ext.hasUpdate && _ext.apk != null) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          key: const ValueKey('extension_info_update_button'),
                          onPressed: _service.isInstalling(_ext.pkg)
                              ? null
                              : _updateExtension,
                          icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                          label: Text(
                            _service.isInstalling(_ext.pkg)
                                ? 'Updating…'
                                : 'Update available',
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),

                    // Incognito Mode Tile
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: colors.surface.withValues(alpha: 0.8),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: colors.surfaceHigh.withValues(alpha: 0.2)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.visibility_off_rounded, size: 22, color: colors.textMuted),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Incognito mode',
                                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Pause reading history for extension',
                                  style: TextStyle(fontSize: 12, color: colors.textMuted),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            key: const ValueKey('extension_incognito_switch'),
                            value: isIncognito,
                            onChanged: (val) {
                              unawaited(HapticFeedback.selectionClick());
                              _service.setExtensionIncognito(_ext.pkg, val);
                            },
                          ),
                        ],
                      ),
                    ),
                    if (_ext.sources.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      // All-sources search switch. The persisted setting is
                      // per source id and had no UI at all, so it could never
                      // be changed; this applies it to the whole extension.
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: colors.surface.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: colors.surfaceHigh.withValues(alpha: 0.2)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.travel_explore_rounded, size: 22, color: colors.textMuted),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Include in global search',
                                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Show this extension when searching All sources',
                                    style: TextStyle(fontSize: 12, color: colors.textMuted),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              key: const ValueKey('extension_global_search_switch'),
                              value: _service.isExtensionIncludedInGlobalSearch(_ext),
                              onChanged: (val) {
                                unawaited(HapticFeedback.selectionClick());
                                _service.setExtensionIncludedInGlobalSearch(_ext, val);
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),

                    // Divider matching Mihon layout
                    Divider(
                      height: 28,
                      thickness: 1,
                      color: colors.surfaceHigh.withValues(alpha: 0.25),
                    ),

                    // Sources / Languages list
                    if (_effectiveSources.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.error_outline_rounded,
                                size: 18, color: AppColors.danger),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'No sources could be loaded',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.danger,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  SelectableText(
                                    _ext.sourcesError ??
                                        'This package exposes no sources. It may need a newer Koma build.',
                                    style: TextStyle(fontSize: 12, color: colors.textMuted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      if (_effectiveSources.length > 1) ...[
                        Builder(
                          builder: (context) {
                            final enabledCount = _effectiveSources
                                .where((s) => _service.isSourceEnabled(s.id))
                                .length;
                            final totalCount = _effectiveSources.length;
                            final allEnabled = enabledCount == totalCount;
                            final allDisabled = enabledCount == 0;
                            final isDark =
                                Theme.of(context).brightness == Brightness.dark;
                            final hairline = context.komaHairline(
                              isDark
                                  ? Colors.white.withValues(alpha: 0.10)
                                  : Colors.black.withValues(alpha: 0.08),
                            );

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    4,
                                    0,
                                    4,
                                    10,
                                  ),
                                  child: Row(
                                    children: [
                                      Text(
                                        'SOURCES',
                                        style: context.komaText.meta.copyWith(
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.7,
                                          color: colors.textMuted,
                                        ),
                                      ),
                                      const Spacer(),
                                      Text(
                                        '$enabledCount / $totalCount active',
                                        style: context.komaText.meta.copyWith(
                                          color: colors.textMuted,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Row(
                                  children: [
                                    Expanded(
                                      child: SizedBox(
                                        height: 38,
                                        child: OutlinedButton.icon(
                                          key: const ValueKey(
                                            'extension_enable_all_button',
                                          ),
                                          onPressed: allEnabled
                                              ? null
                                              : () {
                                                  unawaited(
                                                    HapticFeedback
                                                        .selectionClick(),
                                                  );
                                                  for (final s
                                                      in _effectiveSources) {
                                                    _service.setSourceEnabled(
                                                      s.id,
                                                      true,
                                                    );
                                                  }
                                                },
                                          style: OutlinedButton.styleFrom(
                                            backgroundColor: allEnabled
                                                ? colors.surfaceHigh
                                                    .withValues(alpha: 0.35)
                                                : colors.primary
                                                    .withValues(alpha: 0.14),
                                            foregroundColor: colors.primary,
                                            disabledForegroundColor:
                                                colors.textMuted
                                                    .withValues(alpha: 0.45),
                                            side: BorderSide(
                                              color: allEnabled
                                                  ? hairline
                                                  : colors.primary
                                                      .withValues(alpha: 0.30),
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                            ),
                                            textStyle:
                                                context.komaText.label.copyWith(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          icon: const Icon(
                                            Icons.done_all_rounded,
                                            size: 16,
                                          ),
                                          label: const Text('Enable all'),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: SizedBox(
                                        height: 38,
                                        child: OutlinedButton.icon(
                                          key: const ValueKey(
                                            'extension_disable_all_button',
                                          ),
                                          onPressed: allDisabled
                                              ? null
                                              : () {
                                                  unawaited(
                                                    HapticFeedback
                                                        .selectionClick(),
                                                  );
                                                  for (final s
                                                      in _effectiveSources) {
                                                    _service.setSourceEnabled(
                                                      s.id,
                                                      false,
                                                    );
                                                  }
                                                },
                                          style: OutlinedButton.styleFrom(
                                            backgroundColor: allDisabled
                                                ? colors.surfaceHigh
                                                    .withValues(alpha: 0.35)
                                                : colors.surfaceHigh
                                                    .withValues(alpha: 0.72),
                                            foregroundColor: colors.textPrimary,
                                            disabledForegroundColor:
                                                colors.textMuted
                                                    .withValues(alpha: 0.45),
                                            side: BorderSide(color: hairline),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 12,
                                            ),
                                            textStyle:
                                                context.komaText.label.copyWith(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          icon: const Icon(
                                            Icons.remove_done_rounded,
                                            size: 16,
                                          ),
                                          label: const Text('Disable all'),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                              ],
                            );
                          },
                        ),
                      ],
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surface.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: colors.surfaceHigh.withValues(alpha: 0.2),
                          ),
                        ),
                        child: Column(
                          children: [
                            for (int i = 0; i < _effectiveSources.length; i++) ...[
                              _buildSourceRow(_effectiveSources[i], colors),
                              if (i < _effectiveSources.length - 1)
                                Divider(
                                  height: 1,
                                  color:
                                      colors.surfaceHigh.withValues(alpha: 0.15),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<MihonSourceInfo> get _effectiveSources => _ext.sources;

  static String _formatLanguage(String langCode) {
    switch (langCode.toLowerCase()) {
      case 'en':
        return 'English';
      case 'es':
        return 'Spanish';
      case 'pt':
      case 'pt-br':
        return 'Portuguese';
      case 'fr':
        return 'French';
      case 'ja':
        return 'Japanese';
      case 'zh':
        return 'Chinese';
      case 'ko':
        return 'Korean';
      case 'id':
        return 'Indonesian';
      case 'ru':
        return 'Russian';
      case 'it':
        return 'Italian';
      case 'de':
        return 'German';
      case 'vi':
        return 'Vietnamese';
      case 'tr':
        return 'Turkish';
      case 'ar':
        return 'Arabic';
      case 'all':
        return 'All Languages';
      default:
        return langCode.toUpperCase();
    }
  }

  Widget _buildStatColumn(String top, String bottom, KomaColors colors) {
    return Column(
      children: [
        Text(
          top,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 3),
        Text(
          bottom,
          style: TextStyle(fontSize: 11.5, color: colors.textMuted),
        ),
      ],
    );
  }

  Widget _buildWarningStatColumn(KomaColors colors) {
    final isMixed = _ext.isMixed;
    final isNsfw = _ext.isNsfw;
    final label = isMixed ? 'Mixed' : (isNsfw ? '18+' : 'Safe');
    final color = isMixed
        ? const Color(0xFFFFA000)
        : (isNsfw ? AppColors.danger : const Color(0xFF4CAF50));

    return Column(
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color),
        ),
        const SizedBox(height: 3),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Warning',
              style: TextStyle(fontSize: 11.5, color: colors.textMuted),
            ),
            const SizedBox(width: 2),
            Icon(Icons.info_outline_rounded, size: 11, color: colors.textMuted),
          ],
        ),
      ],
    );
  }

  Widget _buildDivider(KomaColors colors) {
    return Container(
      width: 1,
      height: 28,
      color: colors.surfaceHigh.withValues(alpha: 0.25),
    );
  }

  Widget _buildSourceRow(MihonSourceInfo source, KomaColors colors) {
    final isEnabled = _service.isSourceEnabled(source.id);
    final isSingleSource = _effectiveSources.length <= 1;
    final rowTitle = isSingleSource
        ? _formatLanguage(source.lang.isNotEmpty ? source.lang : _ext.lang)
        : source.name;
    final rowSubtitle = !isSingleSource && source.lang.isNotEmpty && source.lang.toLowerCase() != 'all'
        ? _formatLanguage(source.lang)
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rowTitle,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                if (rowSubtitle != null)
                  Text(
                    rowSubtitle,
                    style: TextStyle(fontSize: 12, color: colors.textMuted),
                  ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(Icons.settings_outlined, size: 20, color: colors.textMuted),
            tooltip: 'Source settings',
            onPressed: () {
              unawaited(HapticFeedback.selectionClick());
              showExtensionPreferencesSheet(
                context,
                sourceId: source.id,
                sourceName: source.name.isNotEmpty ? source.name : _ext.displayName,
                service: _service,
                onOpenWebView: source.baseUrl.isNotEmpty
                    ? () => _openInWebView(source.baseUrl, sourceId: source.id)
                    : null,
              );
            },
          ),
          const SizedBox(width: 4),
          Switch(
            key: ValueKey('extension_source_switch_${source.id}'),
            value: isEnabled,
            onChanged: (val) {
              unawaited(HapticFeedback.selectionClick());
              _service.setSourceEnabled(source.id, val);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildLargeIcon(KomaColors colors) {
    if (_ext.iconBytes != null && _ext.iconBytes!.isNotEmpty) {
      return Image.memory(
        _ext.iconBytes!,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        cacheWidth: 256,
        errorBuilder: (_, _, _) => _fallbackIcon(colors),
      );
    }
    if (_ext.iconUrl != null && _ext.iconUrl!.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: _ext.iconUrl!,
        cacheManager: KomaImageCaches.icons,
        memCacheWidth: 256,
        memCacheHeight: 256,
        fit: BoxFit.contain,
        errorWidget: (_, _, _) => _fallbackIcon(colors),
      );
    }
    return _fallbackIcon(colors);
  }

  Widget _fallbackIcon(KomaColors colors) {
    return Icon(Icons.extension_rounded, size: 40, color: colors.primary);
  }
}
