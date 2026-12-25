import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/detail_args.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/reading_history_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_motion.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/glass/glass.dart';
import '../reader/reader_screen.dart';

/// Day-grouped reading history with instant search, resume, single-chapter vs
/// full-series removal, and real cumulative session duration.
class ReadingHistoryScreen extends StatefulWidget {
  const ReadingHistoryScreen({super.key, this.store});

  final ReadingHistoryStore? store;

  @override
  State<ReadingHistoryScreen> createState() => _ReadingHistoryScreenState();
}

class _ReadingHistoryScreenState extends State<ReadingHistoryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  late final ReadingHistoryStore _store =
      widget.store ?? ReadingHistoryStore.instance;
  String _query = '';
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _store.addListener(_onStoreChanged);
    unawaited(_store.load());
  }

  @override
  void dispose() {
    _store.removeListener(_onStoreChanged);
    _searchFocus.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _openSearch() {
    setState(() => _searching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searching) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchFocus.unfocus();
    setState(() {
      _searching = false;
      _query = '';
      _searchCtrl.clear();
    });
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  String _dayHeading(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat('EEE, MMM d, y').format(day);
  }

  String _formatDuration(int ms) {
    if (ms < 1000) return '';
    final totalSeconds = (ms / 1000).round();
    if (totalSeconds < 60) return '${totalSeconds}s';
    final minutes = totalSeconds ~/ 60;
    if (minutes < 60) return '${minutes}m';
    final hours = minutes ~/ 60;
    final rem = minutes % 60;
    return rem > 0 ? '${hours}h ${rem}m' : '${hours}h';
  }

  void _openEntry(ReadingHistoryEntry entry) {
    Navigator.of(context).pushNamed(
      '/detail',
      arguments: DetailArgs(
        entry: SourceEntry(
          sourceId: entry.sourceId,
          key: entry.sourceKey,
          title: entry.title,
          coverUrl: entry.coverUrl,
        ),
      ),
    );
  }

  void _resumeEntry(ReadingHistoryEntry entry, CatalogProvider? catalog) {
    final source = catalog?.sourceFor(entry.sourceId);
    if (source == null) {
      _openEntry(entry);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          source: source,
          entry: SourceEntry(
            sourceId: entry.sourceId,
            key: entry.sourceKey,
            title: entry.title,
            coverUrl: entry.coverUrl,
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDeleteEntry(ReadingHistoryEntry entry) async {
    final choice = await showKomaGlassDialog<String>(
      context: context,
      title: 'Remove from history?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${entry.title} • ${entry.chapterLabel}',
            style: context.komaText.bodySmall.copyWith(
              color: context.komaColors.textMuted,
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop('chapter'),
            child: const Text('Remove this chapter'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.of(context).pop('series'),
            child: const Text('Remove all for series'),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'chapter') {
      await _store.removeChapter(entry.bookmarkKey, entry.chapterId);
    } else if (choice == 'series') {
      await _store.removeSeries(entry.bookmarkKey);
    }
  }

  Future<void> _confirmClearAll() async {
    final ok = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Clear reading history?',
      content: Text(
        'This removes all recorded history entries and reading durations from this device.',
        style: context.komaText.bodySmall.copyWith(
          color: context.komaColors.textMuted,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Clear all'),
        ),
      ],
    );
    if (ok == true) {
      await _store.clearAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final entries = _store.entries;
    final groups = groupHistoryByDay(entries, query: _query);
    CatalogProvider? catalog;
    BookmarkProvider? bookmarks;
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    try {
      bookmarks = context.read<BookmarkProvider?>();
    } catch (_) {}

    final reduced = KomaMotion.reducedOf(context);
    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) _closeSearch();
      },
      child: Scaffold(
        backgroundColor: colors.background,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              AnimatedSwitcher(
                duration: reduced
                    ? Duration.zero
                    : const Duration(milliseconds: 160),
                child: _searching
                    ? Padding(
                        key: const ValueKey('history_search_header'),
                        padding: const EdgeInsets.fromLTRB(8, 6, 16, 6),
                        child: Row(
                          children: [
                            IconButton(
                              key: const ValueKey('history_search_close'),
                              tooltip: 'Close search',
                              icon: Icon(
                                Icons.arrow_back_rounded,
                                color: colors.textPrimary,
                              ),
                              onPressed: _closeSearch,
                            ),
                            Expanded(
                              child: TextField(
                                key: const ValueKey('history_search_field'),
                                controller: _searchCtrl,
                                focusNode: _searchFocus,
                                autofocus: true,
                                textInputAction: TextInputAction.search,
                                onChanged: (v) => setState(() => _query = v),
                                style: context.komaText.body,
                                decoration: InputDecoration(
                                  hintText: 'Search history...',
                                  suffixIcon: _query.isEmpty
                                      ? null
                                      : IconButton(
                                          tooltip: 'Clear search',
                                          icon: const Icon(
                                            Icons.close_rounded,
                                            size: 18,
                                          ),
                                          onPressed: () {
                                            _searchCtrl.clear();
                                            setState(() => _query = '');
                                          },
                                        ),
                                  filled: true,
                                  fillColor: colors.surfaceHigh,
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide.none,
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide.none,
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(
                                      color: colors.primary,
                                      width: 1.5,
                                    ),
                                  ),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : AppTopBar(
                        key: const ValueKey('history_normal_header'),
                        title: 'History',
                        plainBack: true,
                        showDownloads: false,
                        actions: [
                          SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              key: const ValueKey('history_search_toggle'),
                              tooltip: 'Search history',
                              icon: Icon(
                                Icons.search_rounded,
                                color: colors.textPrimary,
                              ),
                              onPressed: _openSearch,
                            ),
                          ),
                          if (entries.isNotEmpty) ...[
                            const SizedBox(width: 2),
                            SizedBox(
                              width: 44,
                              height: 44,
                              child: IconButton(
                                key: const ValueKey(
                                  'history_clear_all_button',
                                ),
                                tooltip: 'Clear history',
                                icon: Icon(
                                  Icons.delete_sweep_outlined,
                                  color: colors.textPrimary,
                                ),
                                onPressed: _confirmClearAll,
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
              Expanded(
                child: !_store.isLoaded
                    ? const Center(child: CircularProgressIndicator())
                    : groups.isEmpty
                        ? Center(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 32),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(20),
                                    decoration: BoxDecoration(
                                      color: colors.surface,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.history_rounded,
                                      size: 44,
                                      color: colors.textMuted
                                          .withValues(alpha: 0.7),
                                    ),
                                  ),
                                  const SizedBox(height: 18),
                                  Text(
                                    _query.trim().isEmpty
                                        ? 'No reading history yet'
                                        : 'No matching entries',
                                    style: context.komaText.subtitle,
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _query.trim().isEmpty
                                        ? 'Chapters you open will show up here grouped by day.'
                                        : 'Try a different series or chapter title.',
                                    textAlign: TextAlign.center,
                                    style: context.komaText.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.builder(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          4,
                          16,
                          MediaQuery.paddingOf(context).bottom + 24,
                        ),
                        itemCount: groups.length,
                        itemBuilder: (context, gIdx) {
                          final group = groups[gIdx];
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
                                child: Text(
                                  _dayHeading(group.day),
                                  style: context.komaText.label.copyWith(
                                    color: colors.textMuted,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              for (final entry in group.items) ...[
                                Material(
                                  color: colors.surface,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    side: BorderSide(
                                      color: context.komaHairline(
                                        Colors.white.withValues(alpha: 0.06),
                                      ),
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () => _openEntry(entry),
                                    child: Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Row(
                                        children: [
                                          CoverImage(
                                            url: entry.coverUrl,
                                            width: 44,
                                            height: 62,
                                            borderRadius: 8,
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  entry.title.isNotEmpty
                                                      ? entry.title
                                                      : (bookmarks
                                                              ?.forKey(entry
                                                                  .bookmarkKey)
                                                              ?.title ??
                                                          'Unknown series'),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: context
                                                      .komaText.bodyStrong,
                                                ),
                                                const SizedBox(height: 3),
                                                Text(
                                                  [
                                                    entry.chapterLabel,
                                                    DateFormat.jm().format(
                                                      entry.lastReadAt.toLocal(),
                                                    ),
                                                    if (entry.readDurationMs >=
                                                        1000)
                                                      _formatDuration(
                                                        entry.readDurationMs,
                                                      ),
                                                  ].join(' • '),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: context.komaText.meta
                                                      .copyWith(
                                                    color: colors.textMuted,
                                                  ),
                                                ),
                                                if (catalog
                                                        ?.sourceFor(
                                                          entry.sourceId,
                                                        )
                                                        ?.name !=
                                                    null) ...[
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    catalog!
                                                        .sourceFor(
                                                          entry.sourceId,
                                                        )!
                                                        .name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: context.komaText.meta
                                                        .copyWith(
                                                      color: colors.textMuted,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Resume',
                                            icon: Icon(
                                              Icons.play_arrow_rounded,
                                              color: colors.textPrimary,
                                            ),
                                            onPressed: () =>
                                                _resumeEntry(entry, catalog),
                                          ),
                                          IconButton(
                                            tooltip: 'Remove',
                                            icon: Icon(
                                              Icons.delete_outline_rounded,
                                              size: 20,
                                              color: colors.textMuted,
                                            ),
                                            onPressed: () =>
                                                _confirmDeleteEntry(entry),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                              ],
                            ],
                          );
                        },
                      ),
          ),
        ],
      ),
      ),
      ),
    );
  }
}
