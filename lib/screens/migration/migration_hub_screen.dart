import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/source_logo.dart';
import 'migration_config_screen.dart';

class _SourceGroup {
  const _SourceGroup({
    required this.sourceId,
    required this.displayName,
    required this.isInstalled,
    required this.bookmarks,
  });

  final String sourceId;
  final String displayName;
  final bool isInstalled;
  final List<Bookmark> bookmarks;
}

/// Migrate-by-Source hub: lists every source represented in the user's library
/// with installed / missing badges and title counts, then opens a quick title
/// picker into [MigrationConfigScreen].
class MigrationHubScreen extends StatelessWidget {
  const MigrationHubScreen({super.key});

  String _fallbackName(String sourceId) {
    if (sourceId.isEmpty) return 'Local';
    if (sourceId.startsWith('mihon_')) {
      return 'Source ${sourceId.substring(6)}';
    }
    return sourceId;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final bookmarks = context.watch<BookmarkProvider>().all;
    final catalog = context.watch<CatalogProvider>();

    final bySource = <String, List<Bookmark>>{};
    for (final b in bookmarks) {
      bySource.putIfAbsent(b.sourceId, () => []).add(b);
    }

    final groups = <_SourceGroup>[
      for (final entry in bySource.entries)
        _SourceGroup(
          sourceId: entry.key,
          displayName: catalog.sourceFor(entry.key)?.name ??
              _fallbackName(entry.key),
          isInstalled: catalog.sourceFor(entry.key) != null,
          bookmarks: entry.value
            ..sort(
              (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
            ),
        ),
    ]..sort((a, b) {
        // Surface missing / stub sources first because migrating off them is
        // the highest-value action.
        if (a.isInstalled != b.isInstalled) {
          return a.isInstalled ? 1 : -1;
        }
        final countCmp = b.bookmarks.length.compareTo(a.bookmarks.length);
        if (countCmp != 0) return countCmp;
        return a.displayName
            .toLowerCase()
            .compareTo(b.displayName.toLowerCase());
      });

    final dividerColor =
        context.komaHairline(Colors.white.withValues(alpha: 0.07));

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AppTopBar(title: 'Migrate library', plainBack: true),
            if (groups.isEmpty)
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: colors.surfaceHigh,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Icon(
                            Icons.swap_horiz_rounded,
                            size: 30,
                            color: colors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Nothing to migrate yet',
                          style: context.komaText.title.copyWith(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Save titles to your library first, then move them between sources anytime.',
                          textAlign: TextAlign.center,
                          style: context.komaText.bodySmall.copyWith(
                            color: colors.textMuted,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              Expanded(
                child: ListView(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    20,
                    6,
                    20,
                    MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  children: [
                    Text(
                      'Choose a source to move titles from.',
                      style: context.komaText.bodySmall.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: dividerColor),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (var i = 0; i < groups.length; i++) ...[
                            _SourceInventoryRow(
                              group: groups[i],
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => _SourceTitlesPickerScreen(
                                    group: groups[i],
                                  ),
                                ),
                              ),
                            ),
                            if (i < groups.length - 1)
                              Divider(
                                height: 1,
                                thickness: 1,
                                indent: 68,
                                endIndent: 16,
                                color: dividerColor,
                              ),
                          ],
                        ],
                      ),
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

class _SourceInventoryRow extends StatelessWidget {
  const _SourceInventoryRow({
    required this.group,
    required this.onTap,
  });

  final _SourceGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final count = group.bookmarks.length;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                SourceLogo(
                  sourceId: group.sourceId,
                  size: 36,
                  borderRadius: 10,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              group.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.komaText.body.copyWith(
                                color: colors.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (!group.isInstalled) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceHigh,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Not installed',
                                style: context.komaText.meta.copyWith(
                                  color: colors.textMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$count ${count == 1 ? 'title' : 'titles'}',
                        style: context.komaText.meta.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceTitlesPickerScreen extends StatefulWidget {
  const _SourceTitlesPickerScreen({required this.group});

  final _SourceGroup group;

  @override
  State<_SourceTitlesPickerScreen> createState() =>
      _SourceTitlesPickerScreenState();
}

class _SourceTitlesPickerScreenState extends State<_SourceTitlesPickerScreen> {
  late final Set<String> _selectedKeys = {
    for (final b in widget.group.bookmarks) b.key,
  };

  bool get _allSelected =>
      _selectedKeys.length == widget.group.bookmarks.length;

  void _toggleAll() {
    setState(() {
      if (_allSelected) {
        _selectedKeys.clear();
      } else {
        _selectedKeys.addAll(widget.group.bookmarks.map((b) => b.key));
      }
    });
  }

  void _continue() {
    final chosen = widget.group.bookmarks
        .where((b) => _selectedKeys.contains(b.key))
        .toList(growable: false);
    if (chosen.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MigrationConfigScreen(
          selectedBookmarks: chosen,
          excludedOriginSourceId: widget.group.sourceId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final dividerColor =
        context.komaHairline(Colors.white.withValues(alpha: 0.07));
    final count = _selectedKeys.length;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            AppTopBar(
              title: widget.group.displayName,
              plainBack: true,
              actions: [
                TextButton(
                  onPressed: _toggleAll,
                  child: Text(_allSelected ? 'Clear' : 'Select all'),
                ),
              ],
            ),
            Expanded(
              child: ListView.separated(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  20,
                  4,
                  20,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                itemCount: widget.group.bookmarks.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  thickness: 1,
                  indent: 56,
                  color: dividerColor,
                ),
                itemBuilder: (context, index) {
                  final b = widget.group.bookmarks[index];
                  final selected = _selectedKeys.contains(b.key);
                  final progressText = b.chapterCount > 0
                      ? '${b.completedChapterIds.length} / ${b.chapterCount} read'
                      : '${b.completedChapterIds.length} read';
                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () {
                        setState(() {
                          if (selected) {
                            _selectedKeys.remove(b.key);
                          } else {
                            _selectedKeys.add(b.key);
                          }
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            CoverImage(
                              url: b.coverUrl,
                              width: 40,
                              height: 56,
                              borderRadius: 8,
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    b.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.komaText.body.copyWith(
                                      color: colors.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    progressText,
                                    style: context.komaText.meta.copyWith(
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Checkbox(
                              value: selected,
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _selectedKeys.add(b.key);
                                  } else {
                                    _selectedKeys.remove(b.key);
                                  }
                                });
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          decoration: BoxDecoration(
            color: colors.background,
            border: Border(top: BorderSide(color: dividerColor)),
          ),
          child: SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: count > 0 ? _continue : null,
              style: FilledButton.styleFrom(
                backgroundColor: colors.primary,
                foregroundColor: colors.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text('Choose target sources ($count)'),
            ),
          ),
        ),
      ),
    );
  }
}
