import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/catalog_provider.dart';
import '../screens/extensions/extensions_screen.dart';
import '../services/chapter_source.dart';
import '../services/mihon/mihon_source_adapter.dart';
import '../theme/app_theme.dart';
import '../theme/koma_motion.dart';
import '../theme/koma_typography.dart';
import 'glass/koma_glass_sheet.dart';
import 'pressable.dart';
import 'source_logo.dart';

/// The Home header's source switcher.
///
/// One tap opens the quick sheet to switch between Local source and installed
/// community extensions.
class HomeSourceSwitcherPill extends StatelessWidget {
  const HomeSourceSwitcherPill({
    super.key,
    this.pinnedFeedCount = 0,
    this.onManageFeeds,
    this.onSourceSelected,
  });

  /// Number of pinned multi-source feeds configured on Home. When > 0, shown
  /// inline inside the capsule so the user can tell custom feeds are active
  /// without a second standalone button.
  final int pinnedFeedCount;

  /// Optional callback to open the Home feeds manager from inside the unified
  /// Sources & feeds sheet.
  final VoidCallback? onManageFeeds;

  /// Optional callback invoked after switching primary source (e.g. when
  /// pinned custom feeds are active on Home and selecting a source should
  /// jump straight to that source in Discover).
  final ValueChanged<String>? onSourceSelected;

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final source = catalog.primarySource;
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final syncing = catalog.refreshingInBackground;
    final langTag =
        source is MihonSourceAdapter ? source.langAcronym : null;
    final feedsSummary = pinnedFeedCount > 0
        ? ' · $pinnedFeedCount ${pinnedFeedCount == 1 ? 'feed' : 'feeds'}'
        : '';

    return Align(
      alignment: Alignment.centerLeft,
      child: PressableScale(
        key: const ValueKey('home_source_switcher_pill'),
        onTap: () => showKomaSourceQuickSheet(
          context,
          pinnedFeedCount: pinnedFeedCount,
          onManageFeeds: onManageFeeds,
          onSourceSelected: onSourceSelected,
        ),
        semanticLabel:
            '${onManageFeeds != null ? 'Sources and feeds' : 'Switch source'}. ${source.name}${langTag != null ? ' ($langTag)' : ''}$feedsSummary.',
        child: Container(
          height: 34,
          padding: const EdgeInsets.only(left: 7, right: 9),
          decoration: BoxDecoration(
            color: colors.surfaceHigh.withValues(alpha: isDark ? 0.52 : 0.72),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: context.komaHairline(
                Colors.white.withValues(alpha: 0.07),
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _LogoTile(sourceId: source.id, size: 22, radius: 7, logo: 15),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  source.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.komaText.label.copyWith(
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.1,
                  ),
                ),
              ),
              if (langTag != null) ...[
                const SizedBox(width: 5),
                _LangAcronymTag(code: langTag),
              ],
              if (pinnedFeedCount > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '· $pinnedFeedCount ${pinnedFeedCount == 1 ? 'feed' : 'feeds'}',
                  maxLines: 1,
                  style: context.komaText.meta.copyWith(
                    color: colors.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (syncing) ...[
                const SizedBox(width: 6),
                Text(
                  'syncing',
                  style: context.komaText.meta.copyWith(
                    fontSize: 10,
                    color: colors.textMuted.withValues(alpha: 0.7),
                  ),
                ),
              ],
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 15,
                color: colors.textMuted.withValues(alpha: 0.75),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the Koma-only source (and optional Home feeds) picker.
Future<void> showKomaSourceQuickSheet(
  BuildContext context, {
  int pinnedFeedCount = 0,
  VoidCallback? onManageFeeds,
  ValueChanged<String>? onSourceSelected,
}) {
  return showKomaGlassSheet<void>(
    context: context,
    builder: (_) => _SourceQuickSheet(
      pinnedFeedCount: pinnedFeedCount,
      onManageFeeds: onManageFeeds,
      onSourceSelected: onSourceSelected,
    ),
  );
}

class _SourceQuickSheet extends StatelessWidget {
  const _SourceQuickSheet({
    this.pinnedFeedCount = 0,
    this.onManageFeeds,
    this.onSourceSelected,
  });

  final int pinnedFeedCount;
  final VoidCallback? onManageFeeds;
  final ValueChanged<String>? onSourceSelected;

  void _selectSource(BuildContext context, CatalogProvider catalog, String id) {
    HapticFeedback.selectionClick();
    final navigator = Navigator.of(context);
    catalog.setPrimarySource(id);
    if (navigator.mounted) navigator.pop();
    onSourceSelected?.call(id);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final colors = context.komaColors;
    final komaSources = catalog.komaSources;
    final extensions = catalog.visibleExtensionSources;
    final hasAnyInstalledExtensions = catalog.extensionSources.isNotEmpty;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    onManageFeeds != null ? 'Sources & feeds' : 'Switch source',
                    style: context.komaText.title.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                _SheetCloseButton(onTap: () => Navigator.of(context).pop()),
              ],
            ),
            if (onManageFeeds != null) ...[
              const SizedBox(height: 14),
              _ManageFeedsTile(
                pinnedFeedCount: pinnedFeedCount,
                onTap: onManageFeeds!,
              ),
            ],
            const SizedBox(height: 14),
            for (var i = 0; i < komaSources.length; i++) ...[
              if (i > 0) _rowDivider(context),
              _SourceRow(
                source: komaSources[i],
                active: komaSources[i].id == catalog.primarySourceId,
                onTap: () => _selectSource(context, catalog, komaSources[i].id),
              ),
            ],
            const SizedBox(height: 18),
            Text(
              'COMMUNITY EXTENSIONS',
              style: context.komaText.eyebrow.copyWith(
                letterSpacing: 1.6,
                color: colors.textMuted.withValues(alpha: 0.72),
              ),
            ),
            const SizedBox(height: 10),
            if (extensions.isNotEmpty) ...[
              for (var i = 0; i < extensions.length; i++) ...[
                if (i > 0) _rowDivider(context),
                _SourceRow(
                  source: extensions[i],
                  active: extensions[i].id == catalog.primarySourceId,
                  onTap: () =>
                      _selectSource(context, catalog, extensions[i].id),
                ),
              ],
              const SizedBox(height: 14),
            ] else if (hasAnyInstalledExtensions) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  'Installed extensions are hidden by Enabled languages.',
                  style: context.komaText.bodySmall.copyWith(
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
            // Always present, even with no extensions installed: offers a fast
            // "Add Community Extension" shortcut on first launch and "Manage
            // Extensions" once community sources exist.
            _ManageExtensionsTile(hasExtensions: hasAnyInstalledExtensions),
          ],
        ),
      ),
    );
  }

  Widget _rowDivider(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 46),
        child: Divider(
          height: 1,
          thickness: 1,
          color: context.komaHairline(
            Colors.white.withValues(alpha: 0.055),
          ),
        ),
      );
}

/// Top action in the unified Sources & feeds sheet: opens the Home feeds
/// manager in one tap while keeping the icon monochrome per the No-Neon rule.
class _ManageFeedsTile extends StatelessWidget {
  const _ManageFeedsTile({
    required this.pinnedFeedCount,
    required this.onTap,
  });

  final int pinnedFeedCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final subtitle = pinnedFeedCount > 0
        ? '$pinnedFeedCount pinned ${pinnedFeedCount == 1 ? 'rail' : 'rails'}'
        : 'Pin Popular, Latest, or saved searches';

    return Material(
      color: colors.surfaceHigh.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: const ValueKey('source_sheet_manage_feeds_tile'),
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).pop();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.surfaceHigh.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: context.komaHairline(
                      Colors.white.withValues(alpha: 0.06),
                    ),
                  ),
                ),
                child: Icon(
                  Icons.tune_rounded,
                  size: 19,
                  color: colors.textMuted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Home feeds',
                      style: context.komaText.body.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.komaText.meta.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.textMuted.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom action in the source sheet: jumps straight to the extension
/// manager instead of routing the reader through Profile.
///
/// Monochrome by design - the No-Neon rule keeps utility icons on
/// `textMuted`/`surfaceHigh`, never in a colored well.
class _ManageExtensionsTile extends StatelessWidget {
  const _ManageExtensionsTile({required this.hasExtensions});

  final bool hasExtensions;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Material(
      color: colors.surfaceHigh.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          HapticFeedback.selectionClick();
          final navigator = Navigator.of(context);
          // Pop the sheet first so the pushed screen is not dismissed with
          // it when the sheet route goes away.
          navigator.pop();
          navigator.push(
            MaterialPageRoute<void>(
              // With no extensions installed, land on Discover to browse; once
              // extensions exist, land on Installed so management is immediate.
              builder: (_) => ExtensionsScreen(
                initialTab: hasExtensions ? 0 : 1,
              ),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.surfaceHigh.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: context.komaHairline(
                      Colors.white.withValues(alpha: 0.06),
                    ),
                  ),
                ),
                child: Icon(
                  hasExtensions ? Icons.extension_rounded : Icons.add_rounded,
                  size: 19,
                  color: colors.textMuted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  hasExtensions
                      ? 'Manage Extensions'
                      : 'Add Community Extension',
                  style: context.komaText.body.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.textMuted.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.source,
    required this.active,
    required this.onTap,
  });

  final ChapterSource source;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final langTag = source is MihonSourceAdapter
        ? (source as MihonSourceAdapter).langAcronym
        : null;

    return PressableScale(
      onTap: onTap,
      pressedScale: 0.99,
      semanticLabel:
          '${source.name}${langTag != null ? ' ($langTag)' : ''}.'
          '${active ? ' Current source.' : ''}',
      child: AnimatedContainer(
        duration: KomaDurations.short4,
        curve: KomaEasing.emphasizedDecelerate,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        decoration: BoxDecoration(
          color: active
              ? colors.primary.withValues(alpha: 0.10)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active
                ? colors.primary.withValues(alpha: 0.22)
                : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            _LogoTile(sourceId: source.id, size: 34, radius: 10, logo: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      source.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.komaText.body.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (langTag != null) ...[
                    const SizedBox(width: 6),
                    _LangAcronymTag(code: langTag),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (active)
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: colors.primary,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.check_rounded,
                  size: 13,
                  color: colors.onPrimary,
                ),
              )
            else
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.textMuted.withValues(alpha: 0.35),
              ),
          ],
        ),
      ),
    );
  }
}

class _SheetCloseButton extends StatelessWidget {
  const _SheetCloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return PressableScale(
      onTap: onTap,
      semanticLabel: 'Close',
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: colors.surfaceHigh.withValues(alpha: 0.55),
          shape: BoxShape.circle,
        ),
        child: Icon(
          Icons.close_rounded,
          size: 16,
          color: colors.textMuted.withValues(alpha: 0.85),
        ),
      ),
    );
  }
}

/// The source's brand mark on a neutral tile, so a dark logo still reads on a
/// dark sheet.
class _LogoTile extends StatelessWidget {
  const _LogoTile({
    required this.sourceId,
    required this.size,
    required this.radius,
    required this.logo,
  });

  final String sourceId;
  final double size;
  final double radius;
  final double logo;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.surfaceHigh.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Center(
        child: SourceLogo(
          sourceId: sourceId,
          size: logo,
          borderRadius: 4,
        ),
      ),
    );
  }
}

/// Neutral monochrome language acronym pill (e.g. `EN`, `ID`, `PT-BR`).
class _LangAcronymTag extends StatelessWidget {
  const _LangAcronymTag({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: colors.surfaceHigh.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Text(
        code,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: colors.textMuted,
          height: 1.15,
        ),
      ),
    );
  }
}
