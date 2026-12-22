import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/mass_migration_engine.dart';
import '../../services/migration_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/source_logo.dart';
import 'mass_migration_queue_screen.dart';

/// Configures drag-reorderable target source priority order and selective
/// [MigrationFlags] before launching [MassMigrationQueueScreen].
class MigrationConfigScreen extends StatefulWidget {
  const MigrationConfigScreen({
    super.key,
    required this.selectedBookmarks,
    this.excludedOriginSourceId,
  });

  final List<Bookmark> selectedBookmarks;
  final String? excludedOriginSourceId;

  @override
  State<MigrationConfigScreen> createState() => _MigrationConfigScreenState();
}

class _MigrationConfigScreenState extends State<MigrationConfigScreen> {
  final List<ChapterSource> _orderedSources = [];
  final Set<String> _enabledSourceIds = {};
  MigrationFlags _flags = const MigrationFlags();
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSavedFlags());
  }

  Future<void> _loadSavedFlags() async {
    final loaded = await MassMigrationEngine.loadSavedFlags();
    if (!mounted) return;
    setState(() => _flags = loaded);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final catalog = context.read<CatalogProvider>();
    final candidates = catalog.visibleOrderedSources
        .where((s) => s.id != widget.excludedOriginSourceId)
        .toList();
    _orderedSources.addAll(candidates);
    for (final s in candidates) {
      _enabledSourceIds.add(s.id);
    }
  }

  void _updateFlags(MigrationFlags next) {
    setState(() => _flags = next);
    unawaited(MassMigrationEngine.saveFlags(next));
  }

  void _startSearch() {
    final targets = _orderedSources
        .where((s) => _enabledSourceIds.contains(s.id))
        .toList(growable: false);
    if (targets.isEmpty) return;

    Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => MassMigrationQueueScreen(
          bookmarks: widget.selectedBookmarks,
          orderedTargetSources: targets,
          flags: _flags,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final dividerColor =
        context.komaHairline(Colors.white.withValues(alpha: 0.07));
    final enabledCount = _enabledSourceIds.length;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const AppTopBar(title: 'Migration setup', plainBack: true),
            Expanded(
              child: ListView(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  20,
                  8,
                  20,
                  MediaQuery.paddingOf(context).bottom + 24,
                ),
                children: [
                  Text(
                    'Target source priority',
                    style: context.komaText.body.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Matches are checked from top to bottom. Drag to reorder.',
                    style: context.komaText.bodySmall.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_orderedSources.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: dividerColor),
                      ),
                      child: Text(
                        'Install at least one other source extension before migrating.',
                        style: context.komaText.bodySmall.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    )
                  else
                    Container(
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: dividerColor),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ReorderableListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        itemCount: _orderedSources.length,
                        onReorderItem: (oldIndex, newIndex) {
                          setState(() {
                            final moved = _orderedSources.removeAt(oldIndex);
                            _orderedSources.insert(newIndex, moved);
                          });
                        },
                        itemBuilder: (context, index) {
                          final source = _orderedSources[index];
                          final enabled = _enabledSourceIds.contains(source.id);
                          return Material(
                            key: ValueKey('target-src-${source.id}'),
                            color: Colors.transparent,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  contentPadding: const EdgeInsets.fromLTRB(
                                    8,
                                    2,
                                    8,
                                    2,
                                  ),
                                  leading: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ReorderableDragStartListener(
                                        index: index,
                                        child: SizedBox(
                                          width: 36,
                                          height: 48,
                                          child: Icon(
                                            Icons.drag_handle_rounded,
                                            size: 20,
                                            color: colors.textMuted,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      SourceLogo(
                                        sourceId: source.id,
                                        size: 28,
                                        borderRadius: 8,
                                      ),
                                    ],
                                  ),
                                  title: Text(
                                    source.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.komaText.body.copyWith(
                                      color: colors.textPrimary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  trailing: Checkbox(
                                    value: enabled,
                                    onChanged: (v) {
                                      setState(() {
                                        if (v == true) {
                                          _enabledSourceIds.add(source.id);
                                        } else {
                                          _enabledSourceIds.remove(source.id);
                                        }
                                      });
                                    },
                                  ),
                                  onTap: () {
                                    setState(() {
                                      if (enabled) {
                                        _enabledSourceIds.remove(source.id);
                                      } else {
                                        _enabledSourceIds.add(source.id);
                                      }
                                    });
                                  },
                                ),
                                if (index < _orderedSources.length - 1)
                                  Divider(
                                    height: 1,
                                    thickness: 1,
                                    indent: 64,
                                    endIndent: 16,
                                    color: dividerColor,
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 26),
                  Text(
                    'Transfer options',
                    style: context.komaText.body.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: dividerColor),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Material(
                      color: Colors.transparent,
                      child: Column(
                        children: [
                          SwitchListTile.adaptive(
                            title: const Text('Reading progress & chapters'),
                            subtitle: const Text(
                              'Copy read status and last page position',
                            ),
                            value: _flags.chapters,
                            onChanged: (v) => _updateFlags(
                              _flags.copyWith(chapters: v),
                            ),
                          ),
                          Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: dividerColor,
                          ),
                          SwitchListTile.adaptive(
                            title: const Text('Backfill chapters ≤ max read'),
                            subtitle: const Text(
                              'Mark earlier chapters read if numbering shifts',
                            ),
                            value: _flags.chapters && _flags.fillReadUpToMax,
                            onChanged: _flags.chapters
                                ? (v) => _updateFlags(
                                      _flags.copyWith(fillReadUpToMax: v),
                                    )
                                : null,
                          ),
                          Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: dividerColor,
                          ),
                          SwitchListTile.adaptive(
                            title: const Text('Library categories'),
                            value: _flags.categories,
                            onChanged: (v) => _updateFlags(
                              _flags.copyWith(categories: v),
                            ),
                          ),
                          Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: dividerColor,
                          ),
                          SwitchListTile.adaptive(
                            title: const Text('Tracker links'),
                            subtitle: const Text(
                              'Move AniList, MAL, Kitsu, and MU bindings',
                            ),
                            value: _flags.trackers,
                            onChanged: (v) => _updateFlags(
                              _flags.copyWith(trackers: v),
                            ),
                          ),
                          Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: dividerColor,
                          ),
                          SwitchListTile.adaptive(
                            title: const Text('Keep current cover'),
                            value: _flags.customCover,
                            onChanged: (v) => _updateFlags(
                              _flags.copyWith(customCover: v),
                            ),
                          ),
                          Divider(
                            height: 1,
                            indent: 16,
                            endIndent: 16,
                            color: dividerColor,
                          ),
                          SwitchListTile.adaptive(
                            title: const Text('Remove original entries'),
                            subtitle: const Text(
                              'Off keeps both copies in your library',
                            ),
                            value: _flags.deleteOriginal,
                            onChanged: (v) => _updateFlags(
                              _flags.copyWith(deleteOriginal: v),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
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
              onPressed: enabledCount > 0 ? _startSearch : null,
              style: FilledButton.styleFrom(
                backgroundColor: colors.primary,
                foregroundColor: colors.onPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                'Find matches (${widget.selectedBookmarks.length})',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
