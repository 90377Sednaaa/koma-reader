import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../models/detail_args.dart';
import '../../providers/bookmark_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/update_settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/cover_image.dart';

/// Groups saved bookmarks with predicted due dates by normalized local day.
///
/// When [toBeUpdatedOnly] is true, filters to entries due within the next
/// 30 days (including overdue entries).
Map<DateTime, List<Bookmark>> groupUpcomingByDay(
  List<Bookmark> bookmarks,
  Map<String, DateTime> nextDueByKey, {
  required bool toBeUpdatedOnly,
  DateTime? now,
}) {
  final ref = now ?? DateTime.now();
  final horizon = ref.add(const Duration(days: 30));
  final out = <DateTime, List<Bookmark>>{};
  for (final bm in bookmarks) {
    final due = nextDueByKey[bm.key];
    if (due == null) continue;
    if (toBeUpdatedOnly && due.isAfter(horizon)) continue;
    final local = due.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    out.putIfAbsent(day, () => <Bookmark>[]).add(bm);
  }
  for (final list in out.values) {
    list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }
  return out;
}

/// Monthly calendar view surfacing Koma's predicted release cadence from
/// [UpdateSettingsStore.nextDueByKey], with a "To Be Updated" filter toggle.
class UpcomingCalendarScreen extends StatefulWidget {
  const UpcomingCalendarScreen({
    super.key,
    this.settingsStore,
    this.initialMonth,
  });

  final UpdateSettingsStore? settingsStore;
  final DateTime? initialMonth;

  @override
  State<UpcomingCalendarScreen> createState() => _UpcomingCalendarScreenState();
}

class _UpcomingCalendarScreenState extends State<UpcomingCalendarScreen> {
  late DateTime _month;
  DateTime? _selectedDay;
  bool _toBeUpdatedOnly = false;

  UpdateSettingsStore get _settings =>
      widget.settingsStore ?? UpdateSettingsStore.instance;

  @override
  void initState() {
    super.initState();
    final base = widget.initialMonth ?? DateTime.now();
    _month = DateTime(base.year, base.month);
    _selectedDay = DateTime(base.year, base.month, base.day);
    if (!_settings.loaded) {
      _settings.load();
    }
  }

  void _shiftMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _selectedDay = null;
    });
  }

  void _openBookmark(Bookmark bm) {
    Navigator.of(context).pushNamed(
      '/detail',
      arguments: DetailArgs(
        entry: SourceEntry(
          sourceId: bm.sourceId,
          key: bm.sourceKey,
          title: bm.title,
          coverUrl: bm.coverUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final bookmarks = context.watch<BookmarkProvider>().all;
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) {
        final dueMap = _settings.nextDueByKey;
        final grouped = groupUpcomingByDay(
          bookmarks,
          dueMap,
          toBeUpdatedOnly: _toBeUpdatedOnly,
        );

        final firstOfMonth = DateTime(_month.year, _month.month, 1);
        final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
        final leadingBlanks = firstOfMonth.weekday % 7; // Sunday = 0
        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);

        final visibleEntries = <({DateTime day, Bookmark bookmark})>[];
        if (_selectedDay != null) {
          for (final bm in grouped[_selectedDay!] ?? const <Bookmark>[]) {
            visibleEntries.add((day: _selectedDay!, bookmark: bm));
          }
        } else {
          final monthDays = grouped.keys
              .where((d) => d.year == _month.year && d.month == _month.month)
              .toList()
            ..sort();
          for (final day in monthDays) {
            for (final bm in grouped[day]!) {
              visibleEntries.add((day: day, bookmark: bm));
            }
          }
        }

        return Scaffold(
      backgroundColor: colors.background,
      appBar: AppBar(
        title: const Text('Upcoming releases'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Previous month',
                  icon: const Icon(Icons.chevron_left_rounded),
                  onPressed: () => _shiftMonth(-1),
                ),
                Expanded(
                  child: Text(
                    DateFormat('MMMM yyyy').format(_month),
                    textAlign: TextAlign.center,
                    style: context.komaText.title.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Next month',
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: () => _shiftMonth(1),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                key: const ValueKey('upcoming_to_be_updated_chip'),
                label: const Text('To be updated'),
                selected: _toBeUpdatedOnly,
                onSelected: (v) => setState(() => _toBeUpdatedOnly = v),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final label in const ['S', 'M', 'T', 'W', 'T', 'F', 'S'])
                  Expanded(
                    child: Center(
                      child: Text(
                        label,
                        style: context.komaText.meta.copyWith(
                          color: colors.textMuted,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisExtent: 46,
              ),
              itemCount: leadingBlanks + daysInMonth,
              itemBuilder: (context, index) {
                if (index < leadingBlanks) return const SizedBox.shrink();
                final dayNum = index - leadingBlanks + 1;
                final day = DateTime(_month.year, _month.month, dayNum);
                final count = grouped[day]?.length ?? 0;
                final isSelected = _selectedDay == day;
                final isToday = today == day;
                return InkWell(
                  key: ValueKey('upcoming_day_${_month.year}_${_month.month}_$dayNum'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() {
                    _selectedDay = isSelected ? null : day;
                  }),
                  child: Container(
                    margin: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? colors.primary.withValues(alpha: 0.22)
                          : (isToday ? colors.surfaceHigh : Colors.transparent),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '$dayNum',
                          style: context.komaText.bodySmall.copyWith(
                            color: isSelected
                                ? colors.primary
                                : colors.textPrimary,
                            fontWeight: (isSelected || isToday)
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                        if (count > 0)
                          Container(
                            margin: const EdgeInsets.only(top: 2),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 0.5,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primary,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '$count',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: colors.onPrimary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(height: 16),
          Expanded(
            child: visibleEntries.isEmpty
                ? Center(
                    child: Text(
                      _selectedDay != null
                          ? 'No releases predicted for ${DateFormat('MMM d').format(_selectedDay!)}.'
                          : 'No predicted releases this month.',
                      style: context.komaText.bodySmall.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      0,
                      16,
                      MediaQuery.paddingOf(context).bottom + 24,
                    ),
                    itemCount: visibleEntries.length,
                    itemBuilder: (context, index) {
                      final item = visibleEntries[index];
                      final bm = item.bookmark;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(14),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _openBookmark(bm),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Row(
                                children: [
                                  CoverImage(
                                    url: bm.coverUrl,
                                    nativeSourceId:
                                        mihonNativeSourceIdFrom(bm.sourceId),
                                    width: 40,
                                    height: 56,
                                    borderRadius: 8,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          bm.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.komaText.bodyStrong,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          DateFormat('EEE, MMM d')
                                              .format(item.day),
                                          style: context.komaText.meta.copyWith(
                                            color: colors.textMuted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
      },
    );
  }
}
