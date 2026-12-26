import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../screens/profile/download_queue_screen.dart';
import '../services/download_service.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'shell_metrics.dart';

/// Circular frosted-glass icon button used across top bars.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 48,
    this.visualSize,
    this.iconColor,
    this.semanticLabel,
  });

  final IconData icon;
  final VoidCallback onTap;

  /// Outer hit-target size; 48dp meets the minimum tap target.
  final double size;

  /// Optional smaller visual diameter for the glass circle centered inside the
  /// [size] hit target (e.g. 40dp on Title Details).
  final double? visualSize;

  /// Optional override for the icon color (e.g. Colors.white over dark covers).
  final Color? iconColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    // White glass is invisible on a light background unless forced white over a
    // dark backdrop; tint with black on light surfaces otherwise.
    final isLight = Theme.of(context).brightness == Brightness.light;
    final forceDarkBackdrop = iconColor == Colors.white;
    final discSize = visualSize ?? size;
    final disc = ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Material(
          color: forceDarkBackdrop
              ? Colors.black.withValues(alpha: 0.28)
              : (isLight ? Colors.black : Colors.white)
                  .withValues(alpha: isLight ? 0.05 : 0.07),
          shape: CircleBorder(
            side: BorderSide(
              color: forceDarkBackdrop
                  ? Colors.white.withValues(alpha: 0.16)
                  : context.komaHairline(const Color(0x14FFFFFF)),
            ),
          ),
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: SizedBox(
              width: discSize,
              height: discSize,
              child: Icon(
                icon,
                size: discSize * 0.50,
                color: iconColor,
              ),
            ),
          ),
        ),
      ),
    );

    return Semantics(
      button: true,
      label: semanticLabel,
      container: semanticLabel != null,
      child: visualSize == null
          ? disc
          : SizedBox(
              width: size,
              height: size,
              child: Center(child: disc),
            ),
    );
  }
}

/// Modern translucent top bar: blurred glass or borderless back button, bold
/// title, optional trailing actions. Sits over scrolling content.
class AppTopBar extends StatelessWidget {
  const AppTopBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.showBack = true,
    this.showDownloads = true,
    this.plainBack = false,
    this.backVisualSize,
    this.backIconColor,
  });

  final String title;
  final List<Widget> actions;
  final bool showBack;

  /// Whether to surface the global download-queue indicator. Screens that
  /// already own their download affordances (Title Details) opt out so a
  /// running queue does not add a fourth trailing button to the top bar.
  final bool showDownloads;

  /// When true, renders a clean borderless back arrow without the circular
  /// frosted-glass container.
  final bool plainBack;

  /// Optional smaller circular diameter when [plainBack] is false.
  final double? backVisualSize;

  /// Optional icon color override for the back arrow.
  final Color? backIconColor;

  @override
  Widget build(BuildContext context) {
    var count = 0;
    if (showDownloads) {
      try {
        count = context.select<DownloadService?, int>(
          (d) => (d?.activeTasks.length ?? 0) + (d?.queue.length ?? 0),
        );
      } catch (_) {}
    }
    final hasDownloads = count > 0;

    return SizedBox(
      height: kKomaAppBarHeight,
      child: Padding(
        padding: EdgeInsets.fromLTRB(plainBack ? 8 : 16, 0, 16, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
          if (showBack)
            plainBack
                ? Semantics(
                    button: true,
                    label: 'Back',
                    container: true,
                    child: IconButton(
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        size: 24,
                        color: backIconColor ?? context.komaColors.textPrimary,
                      ),
                      tooltip: 'Back',
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        Navigator.of(context).maybePop();
                      },
                    ),
                  )
                : GlassIconButton(
                    icon: Icons.arrow_back_rounded,
                    visualSize: backVisualSize,
                    iconColor: backIconColor,
                    semanticLabel: 'Back',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                left: showBack ? (plainBack ? 4 : 12) : 4,
                right: actions.isEmpty ? 4 : 4,
              ),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.komaText.title,
              ),
            ),
          ),
          if (showDownloads && hasDownloads) ...[
            Stack(
              clipBehavior: Clip.none,
              children: [
                Semantics(
                  button: true,
                  label: 'Download queue',
                  container: true,
                  child: IconButton(
                    icon: Icon(
                      Icons.downloading_rounded,
                      size: 22,
                      color: context.komaColors.textPrimary,
                    ),
                    tooltip: 'Download queue',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 44,
                    ),
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const DownloadQueueScreen(),
                        ),
                      );
                    },
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: context.komaColors.primary,
                        shape: BoxShape.circle,
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$count',
                        // onPrimary, not Colors.black: the badge sits on the
                        // preset's accent, and black on violet/brown presets
                        // failed 4.5:1 while the theme already knows the
                        // readable foreground for that accent.
                        style: context.komaText.badge.copyWith(
                          color: context.komaColors.onPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 4),
          ],
          ...actions,
        ],
      ),
      ),
    );
  }
}
