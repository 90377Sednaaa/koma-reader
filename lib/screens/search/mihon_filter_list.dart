import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../services/mihon/mihon_extension_model.dart';
import '../../theme/app_theme.dart';
import '../../widgets/pressable.dart';
import 'mihon_select_picker.dart';

/// Tachiyomi's tri-state accent colors: include is green, exclude is the
/// app-wide danger red.
const Color _kIncludeGreen = Color(0xFF00E676);
const Color _kExcludeRed = AppColors.danger;

/// How many chips a group renders before folding. Long vocabularies (external source
/// ships ~53 genres) were the reason this sheet dropped frames: every chip was
/// built and laid out on every scroll frame.
const int _kGroupFoldLimit = 18;

/// Renders a mutable [MihonFilter] tree.
///
/// The CALLER owns [filters]: every tap mutates it in place, so a sheet's
/// Cancel and Apply semantics stay in one place instead of being raced by a
/// child that already committed its state.
///
/// Give this widget a fresh [Key] whenever the caller replaces [filters]
/// wholesale (Reset). Text controllers and per-group chip searches are bound to
/// the filter objects they were created for, so a new key disposes them
/// cleanly rather than letting them describe filters that no longer exist.
class MihonFilterList extends StatefulWidget {
  const MihonFilterList({
    super.key,
    required this.filters,
    this.onChanged,
    this.padding = const EdgeInsets.fromLTRB(20, 16, 20, 24),
    this.scrollable = false,
  });

  final List<MihonFilter> filters;

  /// Called after any value changed. The list has already rebuilt itself; the
  /// callback exists for chrome that lives outside it (a header badge).
  final VoidCallback? onChanged;

  final EdgeInsets padding;

  /// When true, wraps the filter elements in a scrollable view.
  /// When false (default for inline cards), renders as a lightweight Column.
  final bool scrollable;

  @override
  State<MihonFilterList> createState() => _MihonFilterListState();
}

class _MihonFilterListState extends State<MihonFilterList> {
  /// One controller per text filter, created once and disposed with the state.
  /// The previous implementation built a fresh `TextEditingController` inside
  /// `build()`, leaking one per frame and dropping characters mid-typing.
  final Map<String, TextEditingController> _textControllers = {};

  /// Narrowing fields for long chip groups, keyed by the group's slot.
  final Map<String, TextEditingController> _chipControllers = {};
  final Map<String, ValueNotifier<String>> _chipQueries = {};

  /// Groups the reader unfolded past [_kGroupFoldLimit].
  final Set<String> _expanded = {};

  /// Slot of the large Select filter whose picker is currently expanded inline.
  /// Only one is open at a time so the sheet's height stays bounded. Replaces
  /// the old second `showModalBottomSheet` that used to push a second
  /// ModalRoute (scrim + transition) on top of the Filters sheet.
  String? _activePickerSlot;

  @override
  void didUpdateWidget(covariant MihonFilterList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A slot is '$index:$name'. After a source switch or a filter reset the
    // same key can describe a completely different Select, so never carry an
    // expanded picker across a new filter tree.
    if (!identical(oldWidget.filters, widget.filters)) {
      _activePickerSlot = null;
    }
  }

  @override
  void dispose() {
    for (final controller in _textControllers.values) {
      controller.dispose();
    }
    for (final controller in _chipControllers.values) {
      controller.dispose();
    }
    for (final notifier in _chipQueries.values) {
      notifier.dispose();
    }
    super.dispose();
  }

  /// Outline for idle chips, fields and cards. The old stroke was the surface
  /// colour at 20-35% opacity, which is the sheet colour - the controls looked
  /// borderless. A light stroke keeps every option readable as a control.
  Color get _idleBorder =>
      context.komaHairline(Colors.white.withValues(alpha: 0.18));

  String _slotKey(int index, String name) => '$index:$name';

  TextEditingController _textController(String key, String initial) =>
      _textControllers.putIfAbsent(key, () => TextEditingController(text: initial));

  TextEditingController _chipController(String key) =>
      _chipControllers.putIfAbsent(key, TextEditingController.new);

  ValueNotifier<String> _chipQuery(String key) =>
      _chipQueries.putIfAbsent(key, () => ValueNotifier(''));

  void _commit() {
    setState(() {});
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final content = Padding(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < widget.filters.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            KeyedSubtree(
              key: ValueKey('mihon-filter-$i'),
              child: RepaintBoundary(
                child: _buildFilter(colors, widget.filters[i], i),
              ),
            ),
          ],
        ],
      ),
    );

    if (widget.scrollable) {
      return SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: content,
      );
    }
    return content;
  }

  // --------------------------------------------------------------- builders

  Widget _buildFilter(KomaColors colors, MihonFilter filter, int index) {
    if (filter is MihonFilterHeader) {
      return Padding(
        padding: const EdgeInsets.only(left: 2, top: 2),
        child: Text(
          filter.name.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
            color: colors.textMuted,
          ),
        ),
      );
    }

    if (filter is MihonFilterSeparator) {
      return Divider(height: 1, color: colors.surfaceHigh);
    }

    if (filter is MihonFilterSort) {
      return _card(
        colors,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    filter.name,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                ),
                PressableScale(
                  onTap: () {
                    filter.ascending = !filter.ascending;
                    _commit();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: colors.surfaceHigh,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: _idleBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          filter.ascending
                              ? Icons.arrow_upward_rounded
                              : Icons.arrow_downward_rounded,
                          size: 13,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          filter.ascending ? 'Asc' : 'Desc',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: colors.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _chipWrap(
              colors,
              values: filter.values,
              isSelected: (i) => filter.selectedIndex == i,
              onTap: (i) {
                filter.selectedIndex = i;
                _commit();
              },
            ),
          ],
        ),
      );
    }

    if (filter is MihonFilterSelect) {
      return _selectCard(
        colors,
        slot: _slotKey(index, filter.name),
        name: filter.name,
        values: filter.values,
        state: filter.state,
        onChanged: (value) {
          filter.state = value;
          _commit();
        },
      );
    }

    if (filter is MihonFilterCheckBox) {
      return _card(
        colors,
        Row(
          children: [
            Expanded(
              child: Text(
                filter.name,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
            Switch(
              value: filter.state,
              onChanged: (value) {
                HapticFeedback.selectionClick();
                filter.state = value;
                _commit();
              },
            ),
          ],
        ),
      );
    }

    if (filter is MihonFilterText) {
      final key = _slotKey(index, filter.name);
      final controller = _textController(key, filter.state);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        decoration: _cardDecoration(colors),
        child: TextField(
          controller: controller,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: TextStyle(fontSize: 13.5, color: colors.textPrimary),
          decoration: InputDecoration(
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            hintText: filter.name,
            hintStyle: TextStyle(color: colors.textMuted, fontSize: 13),
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
          ),
          onChanged: (value) {
            filter.state = value;
            widget.onChanged?.call();
          },
        ),
      );
    }

    if (filter is MihonFilterTriState) {
      return Align(
        alignment: Alignment.centerLeft,
        child: _triStateChip(colors, filter),
      );
    }

    if (filter is MihonFilterGroup) {
      return _groupCard(colors, filter, index);
    }

    return const SizedBox.shrink();
  }

  Widget _groupCard(KomaColors colors, MihonFilterGroup group, int index) {
    final key = _slotKey(index, group.name);
    final query = _chipQuery(key);
    final blockItems = <(int, MihonFilter)>[];
    final chips = <MihonFilter>[];
    for (var childIdx = 0; childIdx < group.items.length; childIdx++) {
      final item = group.items[childIdx];
      if (item is MihonFilterTriState || item is MihonFilterCheckBox) {
        chips.add(item);
      } else {
        blockItems.add((childIdx, item));
      }
    }

    return _card(
      colors,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  group.name,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              if (_activeInGroup(group) > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${_activeInGroup(group)}',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      color: colors.primary,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          // Block-level filters (Select, Text, Sort, Header, Separator) need a
          // bounded width and cannot live inside the chip Wrap.
          for (final (childIdx, item) in blockItems) ...[
            _groupBlockItem(colors, index: index, childIdx: childIdx, item: item),
            const SizedBox(height: 8),
          ],
          if (chips.isNotEmpty) ...[
            if (chips.length > 12) _chipSearchField(colors, key, group.name, query),
            ValueListenableBuilder<String>(
              valueListenable: query,
              builder: (context, query, _) {
                final matching = _matching(chips, query);
                final expanded = _expanded.contains(key);
                final folded = !expanded && matching.length > _kGroupFoldLimit;
                final visible = folded ? matching.take(_kGroupFoldLimit).toList() : matching;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (matching.isEmpty)
                      Text(
                        'No match',
                        style: TextStyle(fontSize: 12, color: colors.textMuted),
                      )
                    else
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final item in visible) _groupChip(colors, item),
                        ],
                      ),
                    if (folded)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: PressableScale(
                          onTap: () => setState(() => _expanded.add(key)),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                            decoration: BoxDecoration(
                              color: colors.surfaceHigh,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _idleBorder,
                              ),
                            ),
                            child: Text(
                              'Show all ${matching.length}',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: colors.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (expanded && matching.length > _kGroupFoldLimit)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: PressableScale(
                          onTap: () => setState(() => _expanded.remove(key)),
                          child: Text(
                            'Show less',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _groupBlockItem(
    KomaColors colors, {
    required int index,
    required int childIdx,
    required MihonFilter item,
  }) {
    if (item is MihonFilterSelect) {
      return _groupSelect(
        colors,
        index: index,
        childIdx: childIdx,
        item: item,
        onChanged: (value) {
          item.state = value;
          _commit();
        },
      );
    }
    if (item is MihonFilterText) {
      final slot = '$index:$childIdx:${item.name}';
      final controller = _textController(slot, item.state);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        decoration: BoxDecoration(
          color: colors.surfaceHigh.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _idleBorder),
        ),
        child: TextField(
          controller: controller,
          scrollPadding: const EdgeInsets.only(bottom: 120),
          style: TextStyle(fontSize: 13, color: colors.textPrimary),
          decoration: InputDecoration(
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            hintText: item.name,
            hintStyle: TextStyle(color: colors.textMuted, fontSize: 12.5),
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
          ),
          onChanged: (value) {
            item.state = value;
            widget.onChanged?.call();
          },
        ),
      );
    }
    if (item is MihonFilterSort) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.name,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              PressableScale(
                onTap: () {
                  item.ascending = !item.ascending;
                  _commit();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: colors.surfaceHigh,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        item.ascending
                            ? Icons.arrow_upward_rounded
                            : Icons.arrow_downward_rounded,
                        size: 12,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        item.ascending ? 'Asc' : 'Desc',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: colors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _chipWrap(
            colors,
            values: item.values,
            isSelected: (i) => item.selectedIndex == i,
            onTap: (i) {
              item.selectedIndex = i;
              _commit();
            },
          ),
        ],
      );
    }
    if (item is MihonFilterHeader) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          item.name.toUpperCase(),
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.7,
            color: colors.textMuted,
          ),
        ),
      );
    }
    if (item is MihonFilterSeparator) {
      return Divider(height: 1, color: colors.surfaceHigh);
    }
    return const SizedBox.shrink();
  }

  /// Narrows a group's chips, but never hides an applied filter: a chip the
  /// reader already set must stay visible even when the query excludes it.
  List<MihonFilter> _matching(List<MihonFilter> items, String query) {
    if (query.isEmpty) return items;
    final needle = query.toLowerCase();
    return [
      for (final item in items)
        if (item.name.toLowerCase().contains(needle) || _isSet(item)) item,
    ];
  }

  bool _isSet(MihonFilter item) {
    if (item is MihonFilterTriState) return item.state != 0;
    if (item is MihonFilterCheckBox) return item.state;
    if (item is MihonFilterSelect) return item.state != 0;
    if (item is MihonFilterText) return item.state.trim().isNotEmpty;
    if (item is MihonFilterSort) return item.selectedIndex != 0;
    return false;
  }

  int _activeInGroup(MihonFilterGroup group) {
    var count = 0;
    for (final item in group.items) {
      if (_isSet(item)) count++;
    }
    return count;
  }

  Widget _groupChip(KomaColors colors, MihonFilter item) {
    if (item is MihonFilterTriState) return _triStateChip(colors, item);
    if (item is MihonFilterCheckBox) return _checkChip(colors, item);
    return const SizedBox.shrink();
  }

  Widget _chipSearchField(
    KomaColors colors,
    String key,
    String label,
    ValueNotifier<String> notifier,
  ) {
    final controller = _chipController(key);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: ValueListenableBuilder<String>(
        valueListenable: notifier,
        builder: (context, query, _) => Container(
          height: 38,
          clipBehavior: Clip.antiAlias,
          padding: const EdgeInsets.only(left: 11, right: 2),
          decoration: BoxDecoration(
            color: colors.surfaceHigh,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _idleBorder),
          ),
          child: Row(
            children: [
              Icon(Icons.search_rounded, size: 15, color: colors.textMuted),
              const SizedBox(width: 7),
              Expanded(
                child: TextField(
                  controller: controller,
                  scrollPadding: const EdgeInsets.only(bottom: 120),
                  style: TextStyle(fontSize: 12.5, color: colors.textPrimary),
                  decoration: InputDecoration(
                    filled: false,
                    isDense: true,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    hintText: 'Filter ${label.toLowerCase()}',
                    hintStyle: TextStyle(
                      color: colors.textMuted.withValues(alpha: 0.7),
                      fontSize: 12,
                    ),
                    contentPadding: EdgeInsets.zero,
                  ),
                  onChanged: (value) => notifier.value = value.trim(),
                ),
              ),
              if (query.isNotEmpty)
                IconButton(
                  onPressed: () {
                    controller.clear();
                    notifier.value = '';
                  },
                  icon: Icon(Icons.close_rounded, size: 14, color: colors.textMuted),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _triStateChip(KomaColors colors, MihonFilterTriState chip) {
    var background = colors.surfaceHigh.withValues(alpha: 0.5);
    var border = _idleBorder;
    var textColor = colors.textPrimary;
    IconData? icon;

    if (chip.isIncluded) {
      background = _kIncludeGreen.withValues(alpha: 0.2);
      border = _kIncludeGreen;
      textColor = _kIncludeGreen;
      icon = Icons.add_rounded;
    } else if (chip.isExcluded) {
      background = _kExcludeRed.withValues(alpha: 0.2);
      border = _kExcludeRed;
      textColor = _kExcludeRed;
      icon = Icons.remove_rounded;
    }

    return PressableScale(
      onTap: () {
        chip.cycle();
        _commit();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: textColor),
              const SizedBox(width: 4),
            ],
            Text(
              chip.name,
              style: TextStyle(
                fontSize: 12,
                fontWeight: chip.isIgnored ? FontWeight.w500 : FontWeight.w700,
                color: textColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _checkChip(KomaColors colors, MihonFilterCheckBox chip) {
    final selected = chip.state;
    return PressableScale(
      onTap: () {
        chip.state = !chip.state;
        _commit();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? colors.primary.withValues(alpha: 0.2) : colors.surfaceHigh.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? colors.primary : _idleBorder,
          ),
        ),
        child: Text(
          chip.name,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? colors.primary : colors.textPrimary,
          ),
        ),
      ),
    );
  }

  Widget _chipWrap(
    KomaColors colors, {
    required List<String> values,
    required bool Function(int index) isSelected,
    required ValueChanged<int> onTap,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < values.length; i++)
          PressableScale(
            onTap: () => onTap(i),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: isSelected(i)
                    ? colors.primary.withValues(alpha: 0.2)
                    : colors.surfaceHigh.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isSelected(i)
                      ? colors.primary
                      : _idleBorder,
                ),
              ),
              child: Text(
                values[i],
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected(i) ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected(i) ? colors.primary : colors.textPrimary,
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// A Select that lives inside an already-carded group. Unlike
  /// [_selectCard] this does not wrap itself in a second card, but it does
  /// render the same inline picker so large-vocabulary selects in a group
  /// still open without stacking a second modal bottom sheet.
  Widget _groupSelect(
    KomaColors colors, {
    required int index,
    required int childIdx,
    required MihonFilterSelect item,
    required ValueChanged<int> onChanged,
  }) {
    final slot = '$index:$childIdx:${item.name}';
    final active = _activePickerSlot == slot;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _selectRow(
          colors,
          slot: slot,
          name: item.name,
          values: item.values,
          state: item.state,
          active: active,
          onChanged: onChanged,
        ),
        if (active && item.values.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: MihonSelectPicker(
              values: item.values,
              selected: item.state.clamp(0, item.values.length - 1),
              onChanged: (picked) {
                HapticFeedback.selectionClick();
                _activePickerSlot = null;
                onChanged(picked);
              },
            ),
          ),
      ],
    );
  }

  Widget _selectCard(
    KomaColors colors, {
    required String slot,
    required String name,
    required List<String> values,
    required int state,
    required ValueChanged<int> onChanged,
  }) {
    final active = _activePickerSlot == slot;
    return _card(
      colors,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _selectRow(
            colors,
            slot: slot,
            name: name,
            values: values,
            state: state,
            active: active,
            onChanged: onChanged,
          ),
          if (active)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              // Inline picker: stays in the same route as the Filters sheet,
              // so no second ModalRoute/scrim is ever pushed. The picker owns
              // its own list height, so this needs no SizedBox wrapper.
              child: MihonSelectPicker(
                values: values,
                selected: state.clamp(0, values.isEmpty ? 0 : values.length - 1),
                onChanged: (picked) {
                  HapticFeedback.selectionClick();
                  _activePickerSlot = null;
                  onChanged(picked);
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _selectRow(
    KomaColors colors, {
    required String slot,
    required String name,
    required List<String> values,
    required int state,
    required bool active,
    required ValueChanged<int> onChanged,
  }) {
    // A Select with no values would assert inside DropdownButton; an
    // out-of-range state from a stale payload would too.
    final safe = values.isEmpty ? 0 : state.clamp(0, values.length - 1);
    // A huge vocabulary goes through the lazy searchable picker: DropdownButton
    // lays out every item just to size itself.
    final usePicker = values.length > kMihonSelectPickerThreshold;
    return Row(
      children: [
        Expanded(
          child: Text(
            name,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
          ),
        ),
        if (values.isEmpty)
          Text(
            '-',
            style: TextStyle(fontSize: 13, color: colors.textMuted),
          )
        else if (usePicker)
          Flexible(
            child: PressableScale(
              onTap: () {
                setState(() {
                  _activePickerSlot =
                      _activePickerSlot == slot ? null : slot;
                });
              },
              child: Container(
                key: ValueKey('mihon-select-row-$name'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: colors.surfaceHigh.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _idleBorder,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        values[safe],
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      active
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 16,
                      color: colors.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          Flexible(
            child: DropdownButton<int>(
              value: safe,
              isExpanded: true,
              alignment: AlignmentDirectional.centerEnd,
              dropdownColor: colors.surfaceHigh,
              borderRadius: BorderRadius.circular(14),
              underline: const SizedBox.shrink(),
              style: TextStyle(fontSize: 13, color: colors.textPrimary),
              items: [
                for (var i = 0; i < values.length; i++)
                  DropdownMenuItem<int>(
                    value: i,
                    child: Text(
                      values[i],
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: colors.textPrimary),
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value == null) return;
                HapticFeedback.selectionClick();
                onChanged(value);
              },
            ),
          ),
      ],
    );
  }

  BoxDecoration _cardDecoration(KomaColors colors) => BoxDecoration(
        color: colors.surfaceHigh.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _idleBorder),
      );

  Widget _card(KomaColors colors, Widget child) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: _cardDecoration(colors),
      child: child,
    );
  }
}
