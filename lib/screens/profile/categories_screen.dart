import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/bookmark_provider.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_extended_fab.dart';

/// Mihon-style dedicated category management screen.
///
/// Lets the user create, rename, delete, and drag-reorder library categories.
/// Reuses [KomaExtendedFab] (the Title Details floating action button) for
/// adding new categories.
class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _isFabExpanded = ValueNotifier<bool>(true);
  double _lastScrollOffset = 0.0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _isFabExpanded.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.offset;
    final delta = offset - _lastScrollOffset;
    if (offset <= 0) {
      if (!_isFabExpanded.value) _isFabExpanded.value = true;
    } else if (delta > 4.0) {
      if (_isFabExpanded.value) _isFabExpanded.value = false;
    } else if (delta < -4.0) {
      if (!_isFabExpanded.value) _isFabExpanded.value = true;
    }
    _lastScrollOffset = offset;
  }

  Future<void> _showAddDialog() async {
    final provider = context.read<BookmarkProvider>();
    final created = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => _CategoryNameDialog(
        title: 'Add category',
        confirmLabel: 'Add',
        existingNames: provider.categoryNames,
      ),
    );
    if (created != null && created.isNotEmpty && mounted) {
      await provider.addCategory(created);
    }
  }

  Future<void> _showRenameDialog(String oldName) async {
    final provider = context.read<BookmarkProvider>();
    final renamed = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.62),
      builder: (_) => _CategoryNameDialog(
        title: 'Rename category',
        confirmLabel: 'Save',
        initialValue: oldName,
        existingNames: provider.categoryNames
            .where((c) => c.toLowerCase() != oldName.toLowerCase())
            .toList(),
      ),
    );
    if (renamed != null && renamed.isNotEmpty && renamed != oldName && mounted) {
      await provider.renameCategory(oldName, renamed);
    }
  }

  Future<void> _showDeleteDialog(String name, int titleCount) async {
    final provider = context.read<BookmarkProvider>();
    final colors = context.komaColors;
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Delete category?',
      content: Text(
        titleCount > 0
            ? 'Delete "$name"? It will be removed from $titleCount '
                '${titleCount == 1 ? 'title' : 'titles'} in your library.'
            : 'Delete "$name"?',
        style: context.komaText.body,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    );

    if (confirmed == true && mounted) {
      await provider.deleteCategory(name);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final bookmarks = context.watch<BookmarkProvider>();
    final categories = bookmarks.categoryNames;
    final allBookmarks = bookmarks.all;
    final counts = {
      for (final name in categories)
        name: allBookmarks.where((b) => b.categories.contains(name)).length,
    };

    return Scaffold(
      backgroundColor: colors.background,
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      floatingActionButton: ValueListenableBuilder<bool>(
        valueListenable: _isFabExpanded,
        builder: (context, expanded, _) => KomaExtendedFab(
          key: const Key('categories_add_fab'),
          icon: Icons.add_rounded,
          label: 'Add',
          expanded: expanded,
          tooltip: 'Add category',
          onPressed: _showAddDialog,
        ),
      ),
      body: KomaFrostedPageLayout(
        topBar: const AppTopBar(title: 'Categories', plainBack: true),
        bodyBuilder: (context, topInset) => categories.isEmpty
            ? Padding(
                padding: EdgeInsets.only(top: topInset),
                child: _EmptyCategoriesState(colors: colors),
              )
            : ReorderableListView.builder(
                scrollController: _scrollController,
                clipBehavior: Clip.none,
                buildDefaultDragHandles: false,
                padding: EdgeInsets.fromLTRB(
                  16,
                  topInset + 8,
                  16,
                  MediaQuery.paddingOf(context).bottom + 96,
                ),
                      itemCount: categories.length,
                      onReorderStart: (_) => HapticFeedback.mediumImpact(),
                      onReorderItem: (oldIndex, newIndex) {
                        HapticFeedback.selectionClick();
                        bookmarks.reorderCategories(oldIndex, newIndex);
                      },
                      proxyDecorator: (child, index, animation) {
                        return AnimatedBuilder(
                          animation: animation,
                          builder: (context, child) {
                            final t = Curves.easeOutCubic.transform(animation.value);
                            final scale = lerpDouble(1.0, 1.02, t)!;
                            return Transform.scale(
                              scale: scale,
                              child: Material(
                                color: Colors.transparent,
                                elevation: lerpDouble(0, 8, t)!,
                                borderRadius: BorderRadius.circular(16),
                                shadowColor: Colors.black.withValues(alpha: 0.4),
                                child: child,
                              ),
                            );
                          },
                          child: child,
                        );
                      },
                      itemBuilder: (context, index) {
                        final name = categories[index];
                        final count = counts[name] ?? 0;
                        return _CategoryManageTile(
                          key: ValueKey('category-row-$name'),
                          index: index,
                          name: name,
                          titleCount: count,
                          onRename: () => _showRenameDialog(name),
                          onDelete: () => _showDeleteDialog(name, count),
                        );
                      },
                    ),
      ),
    );
  }
}

class _CategoryManageTile extends StatelessWidget {
  const _CategoryManageTile({
    super.key,
    required this.index,
    required this.name,
    required this.titleCount,
    required this.onRename,
    required this.onDelete,
  });

  final int index;
  final String name;
  final int titleCount;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final countLabel =
        titleCount == 1 ? '1 title' : '$titleCount titles';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: SizedBox(
                  width: 44,
                  height: 48,
                  child: Center(
                    child: Icon(
                      Icons.drag_handle_rounded,
                      size: 22,
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.komaText.bodyStrong,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      countLabel,
                      style: context.komaText.meta,
                    ),
                  ],
                ),
              ),
              IconButton(
                key: ValueKey('category-rename-$name'),
                icon: Icon(
                  Icons.edit_outlined,
                  size: 20,
                  color: colors.textMuted,
                ),
                tooltip: 'Rename category',
                onPressed: onRename,
              ),
              IconButton(
                key: ValueKey('category-delete-$name'),
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: AppColors.danger,
                ),
                tooltip: 'Delete category',
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryNameDialog extends StatefulWidget {
  const _CategoryNameDialog({
    required this.title,
    required this.confirmLabel,
    required this.existingNames,
    this.initialValue = '',
  });

  final String title;
  final String confirmLabel;
  final List<String> existingNames;
  final String initialValue;

  @override
  State<_CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends State<_CategoryNameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialValue);
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _errorText = 'Enter a category name');
      return;
    }
    if (widget.existingNames
        .any((c) => c.toLowerCase() == trimmed.toLowerCase())) {
      setState(() => _errorText = 'A category with this name already exists');
      return;
    }
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return KomaGlassDialog(
      title: widget.title,
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        cursorColor: colors.primary,
        style: TextStyle(color: colors.textPrimary),
        decoration: InputDecoration(
          hintText: 'Category name',
          hintStyle: TextStyle(color: colors.textMuted),
          errorText: _errorText,
          isDense: true,
          filled: true,
          fillColor: colors.surface,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
        onChanged: (_) {
          if (_errorText != null) setState(() => _errorText = null);
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: colors.primary,
            foregroundColor: colors.onPrimary,
          ),
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _EmptyCategoriesState extends StatelessWidget {
  const _EmptyCategoriesState({required this.colors});

  final KomaColors colors;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
              child: Icon(
                Icons.label_outline_rounded,
                size: 32,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'No categories yet',
              style: context.komaText.subtitle,
            ),
            const SizedBox(height: 6),
            Text(
              'Tap Add to create categories and drag them into the order you want in your Library.',
              textAlign: TextAlign.center,
              style: context.komaText.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
