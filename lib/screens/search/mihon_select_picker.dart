import 'package:material_ui/material_ui.dart';

import '../../theme/app_theme.dart';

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
    if (needle.isEmpty) return [for (var i = 0; i < widget.values.length; i++) i];
    final result = <int>[];
    for (var i = 0; i < widget.values.length; i++) {
      if (widget.values[i].toLowerCase().contains(needle)) result.add(i);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    // No viewInsets padding here: the host Filters sheet already insets its
    // root for the keyboard. Adding a second inset inline would squeeze this
    // list to almost nothing as soon as the search field gains focus.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: TextField(
              controller: _controller,
              onChanged: (value) => _query.value = value,
              style: TextStyle(fontSize: 13.5, color: colors.textPrimary),
              decoration: InputDecoration(
                hintText: 'Search values',
                hintStyle: TextStyle(fontSize: 13, color: colors.textMuted),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 18,
                  color: colors.textMuted,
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
                      onPressed: () {
                        _controller.clear();
                        _query.value = '';
                      },
                    );
                  },
                ),
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                filled: true,
                fillColor: colors.surfaceHigh.withValues(alpha: 0.4),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        SizedBox(
          height: widget.maxListHeight,
          child: ValueListenableBuilder<String>(
              valueListenable: _query,
              builder: (context, query, _) {
                final matches = _matches(query);
                if (matches.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    child: Text(
                      'No match',
                      style: TextStyle(fontSize: 13, color: colors.textMuted),
                    ),
                  );
                }
                return ListView.builder(
                  primary: false,
                  padding: const EdgeInsets.only(bottom: 14),
                  itemCount: matches.length,
                  itemBuilder: (context, index) {
                    final valueIndex = matches[index];
                    final isSelected = valueIndex == widget.selected;
                    return InkWell(
                      key: ValueKey('mihon-select-$valueIndex'),
                      onTap: () => widget.onChanged(valueIndex),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                widget.values[valueIndex],
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                            if (isSelected)
                              Icon(
                                Icons.check_rounded,
                                size: 18,
                                color: colors.primary,
                              ),
                          ],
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
