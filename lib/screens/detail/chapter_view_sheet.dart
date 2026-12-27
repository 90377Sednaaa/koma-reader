import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../../models/chapter_view_options.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_motion.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/glass/glass.dart';

/// Opens the chapter list's Filter / Sort / Display sheet.
///
/// [options] is the state AT OPEN TIME; the sheet keeps its own live copy
/// from then on so every toggle composes with the previous one. Each change
/// is pushed through [onChanged] immediately, so the chapter list behind
/// the sheet updates as the reader taps - no Apply button, no waiting for
/// the sheet to close.
Future<void> showChapterViewSheet({
  required BuildContext context,
  required ChapterViewOptions options,
  required List<String> originKeys,
  Map<String, int> originCounts = const <String, int>{},
  int totalChapterCount = 0,
  required ValueChanged<ChapterViewOptions> onChanged,
  VoidCallback? onSaveDefault,
  bool hasSavedDefault = false,
}) {
  return showKomaGlassSheet<void>(
    context: context,
    title: 'Chapter view',
    builder: (sheetContext) => _ChapterViewSheet(
      options: options,
      originKeys: originKeys,
      originCounts: originCounts,
      totalChapterCount: totalChapterCount,
      onChanged: onChanged,
      onSaveDefault: onSaveDefault,
      hasSavedDefault: hasSavedDefault,
    ),
  );
}

enum _ViewTab { filter, sort, display }

class _ChapterViewSheet extends StatefulWidget {
  const _ChapterViewSheet({
    required this.options,
    required this.originKeys,
    required this.originCounts,
    this.totalChapterCount = 0,
    required this.onChanged,
    this.onSaveDefault,
    this.hasSavedDefault = false,
  });

  final ChapterViewOptions options;
  final List<String> originKeys;
  final Map<String, int> originCounts;
  final int totalChapterCount;
  final ValueChanged<ChapterViewOptions> onChanged;
  final VoidCallback? onSaveDefault;
  final bool hasSavedDefault;

  @override
  State<_ChapterViewSheet> createState() => _ChapterViewSheetState();
}

class _ChapterViewSheetState extends State<_ChapterViewSheet>
    with TickerProviderStateMixin {
  /// The live state of the drawer. A bottom sheet is its own route: the
  /// widget's constructor arguments are a snapshot that never refreshes
  /// when the screen behind it rebuilds. Keeping the editable state here
  /// means every `copyWith` composes with the previous tap instead of
  /// silently reverting it to the state at open time.
  late ChapterViewOptions _options = widget.options;

  _ViewTab _tab = _ViewTab.filter;
  late bool _savedDefault = widget.hasSavedDefault;

  /// The Scanlator origin list expands inside the Filter tab. It used to push
  /// a SECOND `showModalBottomSheet` on top of this one (a second scrim,
  /// route transition and focus scope for what is really one picker).
  bool _scanlatorOpen = false;

  /// TabController synchronizes the top tab buttons with the TabBarView body
  /// for traditional side-by-side horizontal swipe navigation.
  late final TabController _tabController;
  late final AnimationController _scanlatorController;

  List<String> get _allDisplayOriginKeys => displayOriginKeys(
        originKeys: widget.originKeys,
        hiddenOrigins: _options.hiddenOrigins,
      );

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _ViewTab.values.length, vsync: this);
    _scanlatorController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _tabController.addListener(() {
      if (_tabController.indexIsChanging || !mounted) return;
      final newTab = _ViewTab.values[_tabController.index];
      if (newTab != _tab) {
        setState(() {
          _tab = newTab;
          if (_scanlatorOpen) {
            _scanlatorOpen = false;
            _animateScanlator(false);
          }
        });
      }
    });
  }

  void _animateScanlator(bool open) {
    final target = open ? 1.0 : 0.0;
    if (KomaMotion.reducedOf(context)) {
      _scanlatorController.value = target;
    } else if (open) {
      _scanlatorController.forward();
    } else {
      _scanlatorController.reverse();
    }
  }

  @override
  void dispose() {
    _scanlatorController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  /// Commit a change to the sheet AND the screen behind it in one frame.
  void _update(ChapterViewOptions next) {
    if (next == _options) return;
    setState(() => _options = next);
    widget.onChanged(next);
  }

  /// Buttons and swipes share [_tabController] as the single source of truth.
  void _goToTab(_ViewTab tab) {
    if (_tab == tab) return;
    setState(() {
      _tab = tab;
      if (_scanlatorOpen) {
        _scanlatorOpen = false;
        _animateScanlator(false);
      }
    });
    if (!_tabController.indexIsChanging) {
      _tabController.animateTo(
        tab.index,
        duration: KomaMotion.reducedOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _toggleScanlatorPicker() {
    final next = !_scanlatorOpen;
    setState(() => _scanlatorOpen = next);
    _animateScanlator(next);
  }

  void _closeScanlatorPicker() {
    if (_scanlatorOpen) {
      setState(() => _scanlatorOpen = false);
      _animateScanlator(false);
    }
  }

  /// Live edit: every checkbox writes straight through to the chapter list
  /// behind the sheet. "Done" only collapses the panel, it does not commit.
  void _toggleOrigin(String key) {
    final hidden = {..._options.hiddenOrigins};
    final lower = key.toLowerCase();
    final removed = hidden.where((k) => k.toLowerCase() == lower).toList();
    if (removed.isNotEmpty) {
      hidden.removeAll(removed);
    } else {
      hidden.add(key);
    }
    _update(_options.copyWith(hiddenOrigins: hidden));
  }

  /// 1-tap isolation: hides every origin except [key].
  void _isolateOrigin(String key) {
    final lower = key.toLowerCase();
    final hidden = {
      for (final other in _allDisplayOriginKeys)
        if (other.toLowerCase() != lower) other,
    };
    _update(_options.copyWith(hiddenOrigins: hidden));
  }

  void _showAllOrigins() {
    if (_options.hiddenOrigins.isEmpty) return;
    _update(_options.copyWith(hiddenOrigins: const <String>{}));
  }

  void _resetAll() {
    _update(const ChapterViewOptions());
  }

  void _saveDefault() {
    setState(() => _savedDefault = true);
    widget.onSaveDefault?.call();
  }

  double _heightForTab(int index, double textScale) {
    const filterBase = 296.0;
    final keys = _allDisplayOriginKeys;
    final rowCount = keys.length;
    final allHidden = rowCount > 0 &&
        keys.every((k) => isOriginHidden(k, _options.hiddenOrigins));
    final scanlatorTarget = rowCount == 0
        ? 368.0
        : (340.0 + rowCount * 48.0 + (allHidden ? 54.0 : 0.0))
            .clamp(400.0, 520.0);
    final eased = Curves.easeOutCubic.transform(_scanlatorController.value);
    final base = switch (index) {
      0 => lerpDouble(filterBase, scanlatorTarget, eased)!,
      _ => 164.0,
    };
    return base * textScale;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final hairline = context.komaHairline(Colors.white.withValues(alpha: 0.08));
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.35);
    final options = _options;
    final showFooter = widget.onSaveDefault != null || options.isFiltered;

    final tabView = TabBarView(
      controller: _tabController,
      children: [
        SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: _FilterTab(
            options: options,
            originKeys: widget.originKeys,
            originCounts: widget.originCounts,
            totalChapterCount: widget.totalChapterCount,
            onChanged: _update,
            scanlatorOpen: _scanlatorOpen,
            onToggleScanlator: _toggleScanlatorPicker,
            onToggleOrigin: _toggleOrigin,
            onIsolateOrigin: _isolateOrigin,
            onShowAllOrigins: _showAllOrigins,
            onCloseScanlator: _closeScanlatorPicker,
          ),
        ),
        SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: _SortTab(options: options, onChanged: _update),
        ),
        SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: _DisplayTab(options: options, onChanged: _update),
        ),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // TabBar shares _tabController directly with TabBarView so the
        // underline indicator tracks taps and horizontal swipes 1:1 with
        // zero delay — matching ReaderSettingsSheet.
        TabBar.secondary(
          controller: _tabController,
          dividerColor: hairline,
          indicatorColor: colors.primary,
          indicatorWeight: 2.5,
          labelColor: colors.primary,
          unselectedLabelColor: colors.textMuted,
          labelStyle: context.komaText.bodySmallStrong.copyWith(
            fontWeight: FontWeight.w700,
          ),
          unselectedLabelStyle: context.komaText.bodySmallStrong,
          tabs: const [
            Tab(text: 'Filter'),
            Tab(text: 'Sort'),
            Tab(text: 'Display'),
          ],
          onTap: (index) => _goToTab(_ViewTab.values[index]),
        ),
        // Height interpolates 1:1 directly from _tabController.animation and
        // _scanlatorController so tab taps, swipes, and scanlator expansion
        // resize with zero settle delay.
        Flexible(
          child: AnimatedBuilder(
            animation: Listenable.merge([
              _tabController.animation!,
              _scanlatorController,
            ]),
            child: tabView,
            builder: (context, child) {
              final page = _tabController.animation!.value.clamp(0.0, 2.0);
              final lower = page.floor();
              final upper = page.ceil();
              final height = lerpDouble(
                _heightForTab(lower, textScale),
                _heightForTab(upper, textScale),
                page - lower,
              )!;
              return SizedBox(height: height, child: child);
            },
          ),
        ),
        if (showFooter)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: [
                if (options.isFiltered)
                  TextButton.icon(
                    key: const ValueKey('chapter_view_sheet_reset'),
                    onPressed: _resetAll,
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('Reset'),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.textMuted,
                      textStyle: context.komaText.bodySmallStrong.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                if (widget.onSaveDefault != null)
                  Expanded(
                    child: Align(
                      alignment: options.isFiltered
                          ? Alignment.centerRight
                          : Alignment.center,
                      child: TextButton.icon(
                        onPressed: _saveDefault,
                        icon: Icon(
                          _savedDefault
                              ? Icons.bookmark_added_rounded
                              : Icons.bookmark_add_outlined,
                          size: 18,
                        ),
                        label: Text(
                          _savedDefault
                              ? 'Update default for this title'
                              : 'Save as default for this title',
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: colors.primary,
                          textStyle: context.komaText.bodySmallStrong.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Grouped surface card matching ReaderSettingsSheet's option containers,
/// with subtle hairline dividers between rows.
class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final hairline = context.komaHairline(Colors.white.withValues(alpha: 0.06));
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: hairline),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Filter tab: Downloaded only, Unread only and the inline Scanlator origin
/// picker.
class _FilterTab extends StatelessWidget {
  const _FilterTab({
    required this.options,
    required this.originKeys,
    required this.originCounts,
    required this.totalChapterCount,
    required this.onChanged,
    required this.scanlatorOpen,
    required this.onToggleScanlator,
    required this.onToggleOrigin,
    required this.onIsolateOrigin,
    required this.onShowAllOrigins,
    required this.onCloseScanlator,
  });

  final ChapterViewOptions options;
  final List<String> originKeys;
  final Map<String, int> originCounts;
  final int totalChapterCount;
  final ValueChanged<ChapterViewOptions> onChanged;
  final bool scanlatorOpen;
  final VoidCallback onToggleScanlator;
  final ValueChanged<String> onToggleOrigin;
  final ValueChanged<String> onIsolateOrigin;
  final VoidCallback onShowAllOrigins;
  final VoidCallback onCloseScanlator;

  @override
  Widget build(BuildContext context) {
    final originActive = options.hiddenOrigins.isNotEmpty;
    final originSummary = describeOriginFilter(
      originKeys: originKeys,
      hiddenOrigins: options.hiddenOrigins,
    );
    return _SectionCard(
      children: [
        _SwitchRow(
          icon: Icons.download_done_rounded,
          title: 'Downloaded only',
          subtitle: 'Show and read downloaded chapters only',
          value: options.downloadedOnly,
          onChanged: (v) =>
              onChanged(options.copyWith(downloadedOnly: v)),
        ),
        _SwitchRow(
          icon: Icons.mark_email_unread_outlined,
          title: 'Unread only',
          subtitle: 'Hide chapters you already finished',
          value: options.unreadOnly,
          onChanged: (v) => onChanged(options.copyWith(unreadOnly: v)),
        ),
        _SwitchRow(
          icon: Icons.bookmark_outline_rounded,
          title: 'Bookmarked only',
          subtitle: 'Show chapters you bookmarked',
          value: options.bookmarkedOnly,
          onChanged: (v) => onChanged(options.copyWith(bookmarkedOnly: v)),
        ),
        _TapRow(
          icon: Icons.groups_2_outlined,
          title: 'Scanlator',
          subtitle: originSummary,
          active: originActive,
          trailing: AnimatedRotation(
            turns: scanlatorOpen ? 0.25 : 0,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: const Icon(Icons.chevron_right_rounded),
          ),
          onTap: onToggleScanlator,
        ),
        // One route, one sheet: the origin list grows in place and the outer
        // AnimatedContainer eases the height change.
        if (scanlatorOpen)
          _ScanlatorPickerInline(
            originKeys: originKeys,
            originCounts: originCounts,
            totalChapterCount: totalChapterCount,
            hiddenOrigins: options.hiddenOrigins,
            onToggle: onToggleOrigin,
            onIsolate: onIsolateOrigin,
            onShowAll: onShowAllOrigins,
            onDone: onCloseScanlator,
          ),
      ],
    );
  }
}

/// Sort tab: one choice at a time.
class _SortTab extends StatelessWidget {
  const _SortTab({required this.options, required this.onChanged});

  final ChapterViewOptions options;
  final ValueChanged<ChapterViewOptions> onChanged;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      children: [
        _RadioRow(
          title: 'Ascending',
          subtitle: 'Oldest chapter first',
          selected: options.ascending,
          onTap: () => onChanged(options.copyWith(ascending: true)),
        ),
        _RadioRow(
          title: 'Descending',
          subtitle: 'Newest chapter first',
          selected: !options.ascending,
          onTap: () => onChanged(options.copyWith(ascending: false)),
        ),
      ],
    );
  }
}

/// Display tab: one choice at a time.
class _DisplayTab extends StatelessWidget {
  const _DisplayTab({required this.options, required this.onChanged});

  final ChapterViewOptions options;
  final ValueChanged<ChapterViewOptions> onChanged;

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      children: [
        _RadioRow(
          title: 'Source title',
          subtitle: 'Ch. 12 - "The Final Battle"',
          selected: options.displayMode == ChapterDisplayMode.sourceTitle,
          onTap: () => onChanged(
            options.copyWith(displayMode: ChapterDisplayMode.sourceTitle),
          ),
        ),
        _RadioRow(
          title: 'Chapter number',
          subtitle: 'Chapter 12',
          selected: options.displayMode == ChapterDisplayMode.chapterNumber,
          onTap: () => onChanged(
            options.copyWith(displayMode: ChapterDisplayMode.chapterNumber),
          ),
        ),
      ],
    );
  }
}

/// Which origins the chapter list and reader may show, expanded INLINE in the
/// Filter tab. Checkbox edits are live; "Done" only collapses the panel.
class _ScanlatorPickerInline extends StatelessWidget {
  const _ScanlatorPickerInline({
    required this.originKeys,
    required this.originCounts,
    required this.totalChapterCount,
    required this.hiddenOrigins,
    required this.onToggle,
    required this.onIsolate,
    required this.onShowAll,
    required this.onDone,
  });

  final List<String> originKeys;
  final Map<String, int> originCounts;
  final int totalChapterCount;
  final Set<String> hiddenOrigins;
  final ValueChanged<String> onToggle;
  final ValueChanged<String> onIsolate;
  final VoidCallback onShowAll;
  final VoidCallback onDone;

  List<String> get _keys => displayOriginKeys(
        originKeys: originKeys,
        hiddenOrigins: hiddenOrigins,
      );

  int? _countFor(String key) {
    final direct = originCounts[key];
    if (direct != null) return direct;
    final lower = key.toLowerCase();
    for (final entry in originCounts.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final keys = _keys;
    final visibleKeys = [
      for (final k in keys)
        if (!isOriginHidden(k, hiddenOrigins)) k,
    ];
    final allHidden = keys.isNotEmpty && visibleKeys.isEmpty;
    final taggedChapterCount = originCounts.values.fold<int>(0, (a, b) => a + b);
    final hasUntaggedChapters =
        totalChapterCount > 0 && totalChapterCount > taggedChapterCount;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 2),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Release origins',
                      style: context.komaText.label.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    Text(
                      'Selected origins also apply while reading',
                      style: context.komaText.meta.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              if (hiddenOrigins.isNotEmpty)
                TextButton(
                  onPressed: onShowAll,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(
                    'Show all',
                    style: context.komaText.label.copyWith(
                      color: colors.textMuted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              TextButton(
                onPressed: onDone,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(
                  'Done',
                  style: context.komaText.bodySmallStrong.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (keys.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: Text(
              'This source does not report scanlator info for these chapters.',
              style: context.komaText.meta.copyWith(
                color: colors.textMuted,
              ),
            ),
          ),
        if (allHidden)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.visibility_off_rounded,
                    size: 15,
                    color: AppColors.danger,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      hasUntaggedChapters
                          ? 'All listed scanlators are hidden — untagged chapters will still show.'
                          : 'All origins are hidden — no chapters will show.',
                      style: context.komaText.meta.copyWith(
                        color: AppColors.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        for (final key in keys)
          Builder(
            builder: (context) {
              final visible = !isOriginHidden(key, hiddenOrigins);
              final isSoleVisible = visible && visibleKeys.length == 1;
              final count = _countFor(key);
              return CheckboxListTile(
                value: visible,
                onChanged: (_) => onToggle(key),
                dense: true,
                contentPadding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: colors.primary,
                checkColor: colors.onPrimary,
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        chapterOriginTitle(key),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.body.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (count != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(
                            alpha: visible ? 0.12 : 0.05,
                          ),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '$count',
                          style: context.komaText.meta.copyWith(
                            fontWeight: FontWeight.w700,
                            color: visible ? colors.primary : colors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                secondary: keys.length > 1 && !isSoleVisible
                    ? TextButton(
                        key: ValueKey('origin_only_$key'),
                        onPressed: () => onIsolate(key),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 2,
                          ),
                          foregroundColor: colors.primary,
                          backgroundColor:
                              colors.primary.withValues(alpha: 0.10),
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          'Only',
                          style: context.komaText.meta.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      )
                    : null,
              );
            },
          ),
        const SizedBox(height: 6),
      ],
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: value ? colors.primary : colors.textMuted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: context.komaText.body.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  subtitle,
                  style: context.komaText.meta,
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _TapRow extends StatelessWidget {
  const _TapRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.active = false,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool active;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: active ? colors.primary : colors.textMuted,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: context.komaText.body.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: context.komaText.meta.copyWith(
                      color: active ? colors.primary : colors.textMuted,
                      fontWeight: active ? FontWeight.w600 : null,
                    ),
                  ),
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

class _RadioRow extends StatelessWidget {
  const _RadioRow({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: selected ? colors.primary : colors.textMuted,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: context.komaText.body.copyWith(
                      fontWeight: FontWeight.w500,
                      color: selected ? colors.primary : colors.textPrimary,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: context.komaText.meta,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
