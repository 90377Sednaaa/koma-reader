import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

/// Horizontally scrolling recent-search chips. Rendered only while the
/// query is empty and history exists (the caller decides); one line,
/// never a wrapping cloud.
class RecentSearchBar extends StatelessWidget {
  const RecentSearchBar({
    super.key,
    required this.queries,
    required this.onTap,
    required this.onRemove,
    required this.onClear,
  });

  final List<String> queries;
  final ValueChanged<String> onTap;
  final ValueChanged<String> onRemove;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    if (queries.isEmpty) return const SizedBox.shrink();
    final colors = context.komaColors;
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.history_rounded, size: 15, color: colors.textMuted),
                  const SizedBox(width: 4),
                  Text(
                    'Recent',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final q in queries)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _RecentChip(
                label: q,
                onTap: () => onTap(q),
                onRemove: () => onRemove(q),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: onClear,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text(
                    'Clear',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentChip extends StatelessWidget {
  const _RecentChip({
    required this.label,
    required this.onTap,
    required this.onRemove,
  });

  final String label;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Material(
      color: colors.surfaceHigh,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
              SizedBox(
                width: 24,
                height: 24,
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: onRemove,
                  child: Icon(Icons.close_rounded,
                      size: 14, color: colors.textMuted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
