import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';

/// Above this many values a `Filter.Select` uses a searchable lazy list
/// instead of a `DropdownButton`.
///
/// `DropdownButton` builds and lays out EVERY item to size itself, so a select
/// carrying hundreds of values turns one row into a large allocation inside an
/// already memory-tight sheet.
const int kMihonSelectPickerThreshold = 25;

/// Lazy, searchable replacement for a large `DropdownButton`, expanded inline
/// inside the Filters sheet (never as a second modal bottom sheet).
///
/// Only rows in the viewport are built, and the filter field narrows the list
/// through a [ValueNotifier] so typing never rebuilds the sheet's other cards.
class MihonSelectPicker extends StatefulWidget {
  const MihonSelectPicker({
    super.key,
    required this.values,
    required this.selected,
    required this.onChanged,
    this.maxListHeight = 240,
  });

  final List<String> values;
  final int selected;

  /// Selecting a value applies it and lets the caller collapse the panel.
  final ValueChanged<int> onChanged;

  /// The list owns its height so an inline caller can never hand it unbounded
  /// vertical constraints (a `Flexible` in a scrollable parent asserts).
  final double maxListHeight;

  @override
  State<MihonSelectPicker> createState() => _MihonSelectPickerState();
}

class _MihonSelectPickerState extends State<MihonSelectPicker> {
  final ValueNotifier<String> _query = ValueNotifier<String>('');
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    _controller.dispose();
    super.dispose();
  }

  List<int> _matches(String query) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) {
      return [for (var i = 0; i < widget.values.length; i++) i];
    }
    final result = <int>[];
    for (var i = 0; i < widget.values.length; i++) {
      if (widget.values[i].toLowerCase().contains(needle)) result.add(i);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fieldBorder = context.komaHairline(
      isDark
          ? Colors.white.withValues(alpha: 0.12)
          : Colors.black.withValues(alpha: 0.10),
    );
    final wellBorder = context.komaHairline(
      isDark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.08),
    );
    final wellFill = colors.background.withValues(alpha: isDark ? 0.36 : 0.55);

    // No viewInsets padding here: the host Filters sheet already insets its
    // root for the keyboard. Adding a second inset inline would squeeze this
    // list to almost nothing as soon as the search field gains focus.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _controller,
          onChanged: (value) => _query.value = value,
          style: context.komaText.bodySmall.copyWith(
            color: colors.textPrimary,
          ),
          decoration: InputDecoration(
            hintText: 'Search values',
            hintStyle: context.komaText.bodySmall,
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 18,
              color: colors.textMuted,
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 38,
              minHeight: 40,
            ),
            suffixIcon: ValueListenableBuilder<String>(
              valueListenable: _query,
              builder: (context, query, _) {
                if (query.isEmpty) return const SizedBox.shrink();
                return IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: colors.textMuted,
                  ),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  onPressed: () {
                    _controller.clear();
                    _query.value = '';
                  },
                );
              },
            ),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            filled: true,
            fillColor: colors.surfaceHigh,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: fieldBorder),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: fieldBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: colors.primary.withValues(alpha: 0.65),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          height: widget.maxListHeight,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: wellFill,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: wellBorder),
          ),
          child: ValueListenableBuilder<String>(
            valueListenable: _query,
            builder: (context, query, _) {
              final matches = _matches(query);
              if (matches.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'No match',
                      style: context.komaText.bodySmall,
                    ),
                  ),
                );
              }
              return ListView.separated(
                primary: false,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: matches.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  thickness: 1,
                  indent: 12,
                  endIndent: 12,
                  color: wellBorder.withValues(alpha: 0.6),
                ),
                itemBuilder: (context, index) {
                  final valueIndex = matches[index];
                  final isSelected = valueIndex == widget.selected;
                  return Material(
                    color: isSelected
                        ? colors.primary.withValues(alpha: 0.12)
                        : Colors.transparent,
                    child: InkWell(
                      key: ValueKey('mihon-select-$valueIndex'),
                      onTap: () => widget.onChanged(valueIndex),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  widget.values[valueIndex],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: (isSelected
                                          ? context.komaText.bodySmallStrong
                                              .copyWith(color: colors.primary)
                                          : context.komaText.bodySmall.copyWith(
                                              color: colors.textPrimary,
                                              fontWeight: FontWeight.w500,
                                            ))
                                      .copyWith(
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                              if (isSelected) ...[
                                const SizedBox(width: 8),
                                Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: colors.primary,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
