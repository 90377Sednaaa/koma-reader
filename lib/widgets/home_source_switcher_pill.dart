import 'package:flutter/material.dart';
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

/// Status ink. Deliberately three values, not four: a Cloudflare solve and a
/// plain failure are both "not usable right now, still trying".
const Color _kReadyInk = Color(0xFF3DDC97);
const Color _kBusyInk = Color(0xFFF2B457);
const Color _kDownInk = Color(0xFFFF6B6B);

({String label, Color ink}) _healthCopy(SourceHealth health) =>
    switch (health) {
      SourceHealth.healthy => (label: 'Ready', ink: _kReadyInk),
      SourceHealth.solvingCloudflare => (
          label: 'Solving challenge',
          ink: _kBusyInk
        ),
      SourceHealth.degraded => (label: 'Degraded', ink: _kBusyInk),
      SourceHealth.cooldown => (label: 'Cooling down', ink: _kDownInk),
    };

/// The Home header's source switcher.
///
/// One tap opens the quick sheet; the dot is live scraper health, so a source
/// that is cooling down after connection failures says so before the reader
/// taps into a blank feed.
class HomeSourceSwitcherPill extends StatelessWidget {
  const HomeSourceSwitcherPill({super.key});

  @override
  Widget build(BuildContext context) {
    final catalog = context.watch<CatalogProvider>();
    final source = catalog.primarySource;
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final health = _healthCopy(source.health);
    final syncing = catalog.refreshingInBackground;
    final langTag =
        source is MihonSourceAdapter ? source.langAcronym : null;

    return Align(
      alignment: Alignment.centerLeft,
      child: PressableScale(
        key: const ValueKey('home_source_switcher_pill'),
        onTap: () => showKomaSourceQuickSheet(context),
        semanticLabel:
            'Switch source. ${source.name}${langTag != null ? ' ($langTag)' : ''}. ${health.label}.',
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
              const SizedBox(width: 7),
              _HealthDot(ink: health.ink, hollow: syncing),
              const SizedBox(width: 1),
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

/// Opens the Koma-only source picker.
Future<void> showKomaSourceQuickSheet(BuildContext context) {
  return showKomaGlassSheet<void>(
    context: context,
    builder: (_) => const _SourceQuickSheet(),
  );
}

class _SourceQuickSheet extends StatelessWidget {
  const _SourceQuickSheet();

  void _selectSource(BuildContext context, CatalogProvider catalog, String id) {
    HapticFeedback.selectionClick();
    final navigator = Navigator.of(context);
    catalog.setPrimarySource(id);
    if (navigator.mounted) navigator.pop();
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
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'KOMA ORIGINAL SOURCES',
                        style: context.komaText.eyebrow.copyWith(
                          letterSpacing: 1.6,
                          color: colors.textMuted.withValues(alpha: 0.72),
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        'Switch source',
                        style: context.komaText.title.copyWith(
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ],
                  ),
                ),
                _SheetCloseButton(onTap: () => Navigator.of(context).pop()),
              ],
            ),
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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Icon(
                hasExtensions ? Icons.extension_rounded : Icons.add_rounded,
                size: 20,
                color: colors.textMuted,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  hasExtensions
                      ? 'Manage Extensions'
                      : 'Add Community Extension',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colors.textMuted.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceRow extends StatelessWidget {  const _SourceRow({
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
    final health = _healthCopy(source.health);
    final langTag =
        source is MihonSourceAdapter ? (source as MihonSourceAdapter).langAcronym : null;

    return PressableScale(
      onTap: onTap,
      pressedScale: 0.99,
      semanticLabel:
          '${source.name}${langTag != null ? ' ($langTag)' : ''}. ${health.label}.'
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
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
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      _HealthDot(ink: health.ink, size: 5),
                      const SizedBox(width: 6),
                      Text(
                        health.label,
                        style: context.komaText.meta.copyWith(
                          color: source.health == SourceHealth.healthy
                              ? colors.textMuted.withValues(alpha: 0.85)
                              : health.ink.withValues(alpha: 0.92),
                        ),
                      ),
                    ],
                  ),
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

/// A 6px status dot with a soft halo. Static on purpose: a header that
/// animates forever is noise, and an indeterminate spinner would keep
/// `pumpAndSettle` from ever settling in tests.
class _HealthDot extends StatelessWidget {
  const _HealthDot({
    required this.ink,
    this.size = 6,
    this.hollow = false,
  });

  final Color ink;
  final double size;
  final bool hollow;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: hollow ? Colors.transparent : ink,
        shape: BoxShape.circle,
        border: hollow
            ? Border.all(color: ink.withValues(alpha: 0.75), width: 1.2)
            : null,
        boxShadow: [
          if (!hollow)
            BoxShadow(
              color: ink.withValues(alpha: 0.38),
              blurRadius: 6,
              spreadRadius: 0.5,
            ),
        ],
      ),
    );
  }
}
