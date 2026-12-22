part of 'search_screen.dart';

/// Clean bottom sheet for picking the active search scope (`All Sources` or a
/// specific installed source). Flat full-width rows on the sheet canvas — no
/// nested cards or chip walls.
class _SourcePickerSheet extends StatelessWidget {
  const _SourcePickerSheet({
    required this.selectedScope,
    required this.sources,
    required this.filterCounts,
    required this.onSelect,
  });

  final String selectedScope;
  final List<ChapterSource> sources;
  final Map<String, int> filterCounts;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final dividerColor =
        context.komaHairline(Colors.white.withValues(alpha: 0.07));

    return KomaGlassSheet(
      title: 'Search source',
      maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.only(
          bottom: MediaQuery.paddingOf(context).bottom + 16,
        ),
        itemCount: sources.length + 1,
        separatorBuilder: (_, _) => Divider(
          height: 1,
          thickness: 1,
          indent: 64,
          endIndent: 20,
          color: dividerColor,
        ),
        itemBuilder: (context, index) {
          if (index == 0) {
            return _SourcePickerRow(
              title: 'All Sources',
              subtitle: 'Search across every enabled source',
              leading: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.surfaceHigh,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.public_rounded,
                  size: 18,
                  color: selectedScope == 'all'
                      ? colors.primary
                      : colors.textMuted,
                ),
              ),
              selected: selectedScope == 'all',
              onTap: () {
                onSelect('all');
                Navigator.of(context).pop();
              },
            );
          }
          final source = sources[index - 1];
          final activeFilters = filterCounts[source.id] ?? 0;
          return _SourcePickerRow(
            title: source.name,
            subtitle: activeFilters > 0
                ? '$activeFilters ${activeFilters == 1 ? 'filter' : 'filters'} active'
                : null,
            leading: SourceLogo(
              sourceId: source.id,
              size: 34,
              borderRadius: 10,
            ),
            selected: selectedScope == source.id,
            onTap: () {
              onSelect(source.id);
              Navigator.of(context).pop();
            },
          );
        },
      ),
    );
  }
}

class _SourcePickerRow extends StatelessWidget {
  const _SourcePickerRow({
    required this.title,
    required this.leading,
    required this.selected,
    required this.onTap,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget leading;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.komaText.body.copyWith(
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: colors.textPrimary,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.meta.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (selected)
                Icon(
                  Icons.check_rounded,
                  size: 19,
                  color: colors.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact dropdown trigger pill shown below the search bar.
class _SourceDropdownTrigger extends StatelessWidget {
  const _SourceDropdownTrigger({
    super.key,
    required this.label,
    required this.leading,
    required this.isAllSources,
    required this.onTap,
  });

  final String label;
  final Widget leading;
  final bool isAllSources;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return PressableScale(
      onTap: onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(17),
          border: Border.all(
            color: isAllSources
                ? context.komaHairline(Colors.white.withValues(alpha: 0.08))
                : colors.primary.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            leading,
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 190),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.komaText.bodySmallStrong.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: colors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact toggle pill tucked beside [_SourceDropdownTrigger] while searching
/// across All Sources (e.g. "Hide empty" and "Pinned").
class _GlobalTogglePill extends StatelessWidget {
  const _GlobalTogglePill({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return PressableScale(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          color: active
              ? colors.primary.withValues(alpha: 0.14)
              : colors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active
                ? colors.primary.withValues(alpha: 0.35)
                : context.komaHairline(Colors.white.withValues(alpha: 0.08)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? colors.primary : colors.textMuted,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: context.komaText.bodySmallStrong.copyWith(
                color: active ? colors.textPrimary : colors.textMuted,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
