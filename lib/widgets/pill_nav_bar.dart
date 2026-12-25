import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/updates_provider.dart';
import '../services/mihon/mihon_extension_service.dart';
import '../theme/app_theme.dart';
import '../theme/koma_motion.dart';
import '../theme/koma_typography.dart';
import 'koma_nav_icon.dart';

/// Floating pill bottom navigation bar used by the main shell.
class PillNavBar extends StatefulWidget {
  const PillNavBar({super.key, required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  static const _items = <(KomaNavIconKind, String)>[
    (KomaNavIconKind.home, 'Home'),
    (KomaNavIconKind.library, 'Library'),
    (KomaNavIconKind.updates, 'Updates'),
    (KomaNavIconKind.profile, 'Profile'),
  ];

  @override
  State<PillNavBar> createState() => _PillNavBarState();
}

class _PillNavBarState extends State<PillNavBar>
    with SingleTickerProviderStateMixin {
  /// Destination index, animated smoothly with zero overshoot.
  late final AnimationController _pill = AnimationController(
    vsync: this,
    value: widget.index.toDouble(),
    upperBound: (PillNavBar._items.length - 1).toDouble(),
  );

  final List<int> _replayTicks =
      List<int>.filled(PillNavBar._items.length, 0);

  void _handleTap(int i) {
    if (i == widget.index) {
      setState(() => _replayTicks[i]++);
    }
    widget.onSelect(i);
  }

  @override
  void didUpdateWidget(PillNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index) {
      final target = widget.index.toDouble();
      if (MediaQuery.disableAnimationsOf(context)) {
        _pill.value = target;
      } else {
        _pill.animateTo(
          target,
          duration: KomaDurations.short4,
          curve: Curves.easeOutCubic,
        );
      }
    }
  }

  @override
  void dispose() {
    _pill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: RepaintBoundary(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.26),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: Container(
                  height: 70,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        colors.surface.withValues(alpha: isDark ? 0.72 : 0.85),
                        colors.surfaceHigh.withValues(alpha: isDark ? 0.72 : 0.85),
                      ],
                    ),
                    border: Border.all(
                      color: context.komaHairline(
                        isDark
                            ? Colors.white.withValues(alpha: 0.12)
                            : Colors.black.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final slot = constraints.maxWidth / PillNavBar._items.length;
                      final pillWidth = (slot - 10).clamp(64.0, slot * 0.90);
                      return Stack(
                        children: [
                          // Sliding active-pill that glides between
                          // destinations and wraps the whole destination
                          // (icon + label) with concentric corners.
                          AnimatedBuilder(
                            animation: _pill,
                            builder: (context, child) {
                              final t = _pill.value.clamp(
                                0.0,
                                PillNavBar._items.length - 1.0,
                              );
                              return Positioned(
                                left: slot * t + (slot - pillWidth) / 2,
                                top: 6,
                                width: pillWidth,
                                height: 58,
                                child: child!,
                              );
                            },
                            child: DecoratedBox(
                              key: const Key('pill_nav_active_pill'),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(22),
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    colors.primary.withValues(alpha: 0.30),
                                    colors.primary.withValues(alpha: 0.12),
                                  ],
                                ),
                                border: Border.all(
                                  color: colors.primary.withValues(alpha: 0.38),
                                ),
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              for (var i = 0; i < PillNavBar._items.length; i++)
                                Expanded(
                                  child: _NavItem(
                                    item: PillNavBar._items[i],
                                    selected: widget.index == i,
                                    knockoutColor: Color.lerp(
                                      colors.surface,
                                      colors.surfaceHigh,
                                      0.5,
                                    )!,
                                    replayTick: _replayTicks[i],
                                    showUpdatesBadge: i == 2,
                                    showUpdateDot: i == 3,
                                    onTap: () => _handleTap(i),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One destination: crisp icon cross-fade and label tint with zero bounce.
class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.item,
    required this.selected,
    required this.knockoutColor,
    required this.replayTick,
    required this.onTap,
    this.showUpdatesBadge = false,
    this.showUpdateDot = false,
  });

  final (KomaNavIconKind, String) item;
  final bool selected;
  final Color knockoutColor;
  final int replayTick;
  final VoidCallback onTap;
  final bool showUpdatesBadge;
  final bool showUpdateDot;

  @override
  Widget build(BuildContext context) {
    final (kind, label) = item;
    final colors = context.komaColors;

    int unreadUpdates = 0;
    if (showUpdatesBadge) {
      try {
        unreadUpdates = context.select<UpdatesProvider?, int>(
          (u) => u?.unseenBadgeCount ?? 0,
        );
      } catch (_) {}
    }

    final iconWidget = KomaNavIcon(
      kind: kind,
      selected: selected,
      color: selected ? colors.primary : colors.textMuted,
      knockoutColor: selected
          ? Color.alphaBlend(
              colors.primary.withValues(alpha: 0.21),
              knockoutColor,
            )
          : knockoutColor,
      replayTick: replayTick,
      size: 22,
    );

    final semanticsLabel = showUpdatesBadge && unreadUpdates > 0
        ? '$label, $unreadUpdates unread'
        : showUpdateDot &&
                MihonExtensionService.instance.pendingUpdateCount > 0
            ? '$label, extension updates available'
            : label;

    return Semantics(
      button: true,
      selected: selected,
      label: semanticsLabel,
      excludeSemantics: true,
      child: InkWell(
      onTap: onTap,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (showUpdatesBadge)
            Stack(
              clipBehavior: Clip.none,
              children: [
                iconWidget,
                if (unreadUpdates > 0)
                  Positioned(
                    right: -6,
                    top: -3,
                    child: Container(
                      key: const Key('pill_nav_updates_badge'),
                      constraints: const BoxConstraints(
                        minWidth: 15,
                        minHeight: 15,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: colors.primary,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: colors.surface,
                          width: 1.5,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        unreadUpdates > 99 ? '99+' : '$unreadUpdates',
                        style: context.komaText.badge.copyWith(
                          color: colors.onPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            )
          else if (showUpdateDot)
            ListenableBuilder(
              listenable: MihonExtensionService.instance,
              builder: (context, _) {
                final hasUpdates =
                    MihonExtensionService.instance.pendingUpdateCount > 0;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    iconWidget,
                    if (hasUpdates)
                      Positioned(
                        right: -3,
                        top: -2,
                        child: Container(
                          key: const Key('pill_nav_profile_update_dot'),
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: colors.primary,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colors.surface,
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            )
          else
            iconWidget,
          const SizedBox(height: 3),
          AnimatedDefaultTextStyle(
            duration: KomaDurations.short3,
            // 10.5 here was the smallest text in the chrome and the only place
            // a nav label sat below the label rung; Material's own navigation
            // bar uses 12 too.
            style: context.komaText.label.copyWith(
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? colors.primary : colors.textMuted,
            ),
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              textScaler: MediaQuery.textScalerOf(context)
                  .clamp(maxScaleFactor: 1.2),
            ),
          ),
        ],
      ),
      ),
    );
  }
}
