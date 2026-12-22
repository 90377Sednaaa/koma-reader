import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';

enum NoticeKind { success, error, info }

/// Inline form feedback strip - replaces floating toasts with a quiet,
/// branded message that lives inside the form flow.
class FormNotice extends StatelessWidget {
  const FormNotice({
    super.key,
    required this.message,
    required this.kind,
  });

  final String message;
  final NoticeKind kind;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final Color accent = switch (kind) {
      NoticeKind.success => AppColors.success,
      NoticeKind.error => AppColors.danger,
      NoticeKind.info => colors.primary,
    };

    final IconData icon = switch (kind) {
      NoticeKind.success => Icons.check_circle_outline_rounded,
      NoticeKind.error => Icons.error_outline_rounded,
      NoticeKind.info => Icons.info_outline_rounded,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.30)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: KomaText.bodySmallStrong.copyWith(height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
