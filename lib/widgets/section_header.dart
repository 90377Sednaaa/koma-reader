import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import 'pressable.dart';

/// Section title row with an optional trailing action link.
///
/// When [onAction] is provided, tapping either the section title or the
/// borderless trailing action label triggers [onAction] with springy
/// [PressableScale] feedback and zero circular/stadium splash overlay.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final row = Row(
      children: [
        Expanded(
          child: Text(title, style: context.komaText.title),
        ),
        if (actionLabel != null) ...[
          const SizedBox(width: 12),
          Text(
            actionLabel!,
            style: context.komaText.label.copyWith(
              fontWeight: FontWeight.w700,
              color: context.komaColors.primary,
            ),
          ),
        ],
      ],
    );

    if (onAction == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: row,
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Semantics(
        button: true,
        label: actionLabel != null ? '$title, $actionLabel' : title,
        child: PressableScale(
          onTap: onAction,
          pressedScale: 0.98,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            alignment: Alignment.centerLeft,
            child: row,
          ),
        ),
      ),
    );
  }
}
