import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../theme/koma_motion.dart';
import '../pressable.dart';

/// Frosted-glass pill dropdown trigger backed by [PressableScale] spring
/// bounce and a smooth 180-degree rotating chevron indicator.
///
/// Replaces raw `PopupMenuButton(child: pill)` (which paints an unclipped
/// rectangular Material InkWell splash/highlight behind rounded pills) with a
/// borderless spring trigger that anchors a styled [showMenu] card beneath it.
class KomaGlassDropdownPill<T> extends StatefulWidget {
  const KomaGlassDropdownPill({
    super.key,
    required this.label,
    required this.itemBuilder,
    required this.onSelected,
    this.tooltip,
    this.onOpened,
    this.onCanceled,
    this.enableBlur = false,
    this.menuConstraints = const BoxConstraints(minWidth: 184, maxWidth: 260),
    this.offset = const Offset(0, 6),
  });

  final String label;
  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T> onSelected;
  final String? tooltip;
  final VoidCallback? onOpened;
  final VoidCallback? onCanceled;
  final bool enableBlur;
  final BoxConstraints menuConstraints;
  final Offset offset;

  @override
  State<KomaGlassDropdownPill<T>> createState() =>
      _KomaGlassDropdownPillState<T>();
}

class _KomaGlassDropdownPillState<T> extends State<KomaGlassDropdownPill<T>> {
  final GlobalKey _anchorKey = GlobalKey();
  bool _isOpen = false;

  Future<void> _openMenu() async {
    if (_isOpen) return;
    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;

    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final items = widget.itemBuilder(context);
    if (items.isEmpty) return;

    final topLeft = box.localToGlobal(
      Offset(widget.offset.dx, box.size.height + widget.offset.dy),
      ancestor: overlay,
    );
    final bottomRight = box.localToGlobal(
      Offset(box.size.width + widget.offset.dx, box.size.height + widget.offset.dy),
      ancestor: overlay,
    );
    final position = RelativeRect.fromRect(
      Rect.fromPoints(topLeft, bottomRight),
      Offset.zero & overlay.size,
    );

    setState(() => _isOpen = true);
    widget.onOpened?.call();

    final T? selected = await showMenu<T>(
      context: context,
      position: position,
      items: items,
      constraints: widget.menuConstraints,
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      color: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.28 : 0.10),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: context.komaHairline(const Color(0x22FFFFFF)),
        ),
      ),
    );

    if (!mounted) {
      _isOpen = false;
      return;
    }
    setState(() => _isOpen = false);

    if (selected != null) {
      widget.onSelected(selected);
    } else {
      widget.onCanceled?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fillTop = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.80);
    final fillBottom = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: 0.62);
    final rimColor = isDark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.black.withValues(alpha: 0.08);

    Widget pill = RepaintBoundary(
      child: DecoratedBox(
        key: _anchorKey,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.08),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: _maybeBlur(
            child: Container(
              constraints: const BoxConstraints(minHeight: 38),
              padding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 7,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [fillTop, fillBottom],
                ),
                border: Border.all(color: rimColor, width: 0.8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.label,
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      color: colors.textPrimary,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: _isOpen ? 0.5 : 0.0,
                    duration: KomaDurations.short3,
                    curve: KomaEasing.emphasizedDecelerate,
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: colors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    pill = Semantics(
      button: true,
      label: widget.tooltip ?? widget.label,
      value: widget.label,
      child: PressableScale(
        onTap: _openMenu,
        pressedScale: 0.95,
        child: pill,
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      pill = Tooltip(message: widget.tooltip!, child: pill);
    }

    return pill;
  }

  Widget _maybeBlur({required Widget child}) {
    if (!widget.enableBlur) return child;
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
      child: child,
    );
  }
}
