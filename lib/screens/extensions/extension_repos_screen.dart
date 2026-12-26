import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/koma_image_caches.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_repo_url.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';

/// Dedicated Extension Store / Repositories management page where users add,
/// reorder, copy, or remove third-party Mihon/Tachiyomi extension repository
/// URLs. Never ships any preconfigured repository URLs.
class ExtensionReposScreen extends StatefulWidget {
  const ExtensionReposScreen({
    super.key,
    this.service,
  });

  final MihonExtensionService? service;

  @override
  State<ExtensionReposScreen> createState() => _ExtensionReposScreenState();
}

class _ExtensionReposScreenState extends State<ExtensionReposScreen> {
  late final MihonExtensionService _service;
  final TextEditingController _urlController = TextEditingController();
  String? _inputError;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? MihonExtensionService.instance;
    unawaited(_service.refreshMissingRepoMetadata());
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _addRepo() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    if (normalizeRepoUrl(url) == null) {
      setState(() => _inputError = 'Enter a valid http(s) repository URL.');
      return;
    }
    final added = await _service.addRepository(url);
    if (!mounted) return;
    if (!added) {
      setState(() => _inputError = 'That repository is already added.');
      return;
    }
    _urlController.clear();
    setState(() {
      _inputError = null;
      _changed = true;
    });
  }

  Future<void> _confirmRemove(String url, String displayName) async {
    final colors = context.komaColors;
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Remove repository?',
      content: Text(
        'Remove $displayName? Already installed extensions stay installed.',
        style: context.komaText.bodySmall.copyWith(color: colors.textMuted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Remove'),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await _service.removeRepository(url);
    if (!mounted) return;
    setState(() => _changed = true);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final borderColor = _inputError != null
        ? AppColors.danger
        : colors.textMuted.withValues(alpha: 0.28);
    final focusedBorderColor =
        _inputError != null ? AppColors.danger : colors.primary;

    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_changed);
        }
      },
      child: Scaffold(
        backgroundColor: colors.background,
        body: KomaFrostedPageLayout(
          topBar: AppTopBar(
            title: 'Extension store',
            plainBack: true,
          ),
          bodyBuilder: (context, topInset) => ListenableBuilder(
            listenable: _service,
            builder: (context, _) {
              final repos = _service.repositories;
              return ListView(
                clipBehavior: Clip.none,
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  20,
                  topInset + 10,
                  20,
                  MediaQuery.paddingOf(context).bottom + 32,
                ),
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: context.komaHairline(
                          Colors.white.withValues(alpha: 0.06),
                        ),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Extension Repositories',
                          style: context.komaText.bodyStrong,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Add a repository index URL to browse and install community extensions.',
                          style: context.komaText.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: TextField(
                                key: const Key('extension_repo_url_field'),
                                controller: _urlController,
                                style: context.komaText.body,
                                onChanged: (_) {
                                  if (_inputError != null) {
                                    setState(() => _inputError = null);
                                  }
                                },
                                onSubmitted: (_) => unawaited(_addRepo()),
                                decoration: InputDecoration(
                                  hintText: 'https://.../index.min.json',
                                  hintStyle: context.komaText.bodySmall,
                                  isDense: true,
                                  filled: true,
                                  fillColor: colors.surfaceHigh
                                      .withValues(alpha: 0.35),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 11,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: borderColor,
                                      width: 1,
                                    ),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: borderColor,
                                      width: 1,
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(
                                      color: focusedBorderColor,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 40),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 8,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(11),
                                ),
                              ),
                              onPressed: _addRepo,
                              child: const Text('Add'),
                            ),
                          ],
                        ),
                        if (_inputError != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            _inputError!,
                            style: const TextStyle(
                              color: AppColors.danger,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 10),
                    child: Text(
                      'ADDED REPOSITORIES (${repos.length})',
                      style: context.komaText.eyebrow,
                    ),
                  ),
                  if (repos.isEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 28,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: context.komaHairline(
                            Colors.white.withValues(alpha: 0.06),
                          ),
                        ),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: colors.surfaceHigh,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.storefront_outlined,
                              size: 24,
                              color: colors.textMuted,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No repositories yet',
                            style: context.komaText.bodyStrong,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Paste a Mihon or Tachiyomi repository link above to discover extensions.',
                            textAlign: TextAlign.center,
                            style: context.komaText.bodySmall,
                          ),
                        ],
                      ),
                    )
                  else
                    for (var index = 0; index < repos.length; index++) ...[
                      if (index > 0) const SizedBox(height: 10),
                      _buildRepoTile(
                        context,
                        url: repos[index],
                        index: index,
                        total: repos.length,
                        colors: colors,
                      ),
                    ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildRepoTile(
    BuildContext context, {
    required String url,
    required int index,
    required int total,
    required KomaColors colors,
  }) {
    final displayName = _service.repoDisplayName(url);
    final iconUrl = _service.repoIconUrl(url);
    final normalized = normalizeRepoUrl(url) ?? url.trim();
    final extCount = _service.repoExtensionCounts[normalized];
    final repoError = _service.repoLastErrors[normalized];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Row(
        children: [
          RepoLogoAvatar(displayName: displayName, iconUrl: iconUrl),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.komaText.bodySmallStrong,
                ),
                const SizedBox(height: 2),
                Text(
                  url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.komaText.meta.copyWith(
                    color: colors.textMuted,
                  ),
                ),
                if (repoError != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    repoError,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.meta.copyWith(
                      color: AppColors.danger,
                    ),
                  ),
                ] else if (extCount != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    '$extCount extensions',
                    style: context.komaText.meta.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (total > 1) ...[
            IconButton(
              icon: Icon(
                Icons.arrow_upward_rounded,
                size: 17,
                color: index == 0
                    ? colors.textMuted.withValues(alpha: 0.3)
                    : colors.textMuted,
              ),
              tooltip: 'Move up',
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              padding: EdgeInsets.zero,
              onPressed: index == 0
                  ? null
                  : () async {
                      await _service.reorderRepositories(index, index - 1);
                      if (!mounted) return;
                      setState(() => _changed = true);
                    },
            ),
            IconButton(
              icon: Icon(
                Icons.arrow_downward_rounded,
                size: 17,
                color: index == total - 1
                    ? colors.textMuted.withValues(alpha: 0.3)
                    : colors.textMuted,
              ),
              tooltip: 'Move down',
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              padding: EdgeInsets.zero,
              onPressed: index == total - 1
                  ? null
                  : () async {
                      await _service.reorderRepositories(index, index + 2);
                      if (!mounted) return;
                      setState(() => _changed = true);
                    },
            ),
          ],
          IconButton(
            icon: Icon(Icons.copy_rounded, size: 17, color: colors.textMuted),
            tooltip: 'Copy repository URL',
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            onPressed: () {
              unawaited(Clipboard.setData(ClipboardData(text: url)));
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  const SnackBar(
                    content: Text('Copied repository URL'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            },
          ),
          IconButton(
            icon: const Icon(
              Icons.delete_outline_rounded,
              size: 19,
              color: AppColors.danger,
            ),
            tooltip: 'Remove repository',
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
            padding: EdgeInsets.zero,
            onPressed: () => unawaited(_confirmRemove(url, displayName)),
          ),
        ],
      ),
    );
  }
}

/// Repository logo/avatar shown on repository rows. Loads the resolved
/// repository icon (explicit `repo.json` icon, GitHub owner avatar, or site
/// favicon) and falls back to a neutral monochrome monogram.
class RepoLogoAvatar extends StatelessWidget {
  const RepoLogoAvatar({
    super.key,
    required this.displayName,
    required this.iconUrl,
  });

  final String displayName;
  final String? iconUrl;

  static String _initialFor(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '';
    for (final rune in trimmed.runes) {
      final ch = String.fromCharCode(rune);
      if (RegExp(r'[A-Za-z0-9]').hasMatch(ch)) {
        return ch.toUpperCase();
      }
    }
    return trimmed.substring(0, 1).toUpperCase();
  }

  Widget _buildMonogramContent(KomaColors colors) {
    final initial = _initialFor(displayName);
    return Center(
      child: initial.isNotEmpty
          ? Text(
              initial,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            )
          : Icon(
              Icons.extension_outlined,
              size: 18,
              color: colors.textMuted,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final url = iconUrl?.trim();
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: colors.surfaceHigh,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colors.textMuted.withValues(alpha: 0.16),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: (url == null || url.isEmpty)
          ? _buildMonogramContent(colors)
          : CachedNetworkImage(
              imageUrl: url,
              cacheManager: KomaImageCaches.icons,
              width: 36,
              height: 36,
              fit: BoxFit.cover,
              memCacheWidth: 96,
              memCacheHeight: 96,
              placeholder: (_, _) => _buildMonogramContent(colors),
              errorWidget: (_, _, _) => _buildMonogramContent(colors),
            ),
    );
  }
}
