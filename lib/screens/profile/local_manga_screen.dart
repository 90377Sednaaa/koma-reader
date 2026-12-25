import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/chapter.dart';
import '../../services/chapter_source.dart';
import '../../services/local_source.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/pressable.dart';
import '../reader/reader_screen.dart';

/// Dedicated browser for reading local `.cbz`, `.zip`, and image-folder manga
/// via [LocalSource].
class LocalMangaScreen extends StatefulWidget {
  const LocalMangaScreen({super.key, this.initialDirectory});

  /// Optional override for tests.
  final Directory? initialDirectory;

  @override
  State<LocalMangaScreen> createState() => _LocalMangaScreenState();
}

class _LocalMangaScreenState extends State<LocalMangaScreen> {
  static const String _dirPrefKey = 'koma_local_manga_dir_v1';

  Directory? _rootDir;
  Directory? _cacheDir;
  LocalSource? _source;
  List<SourceEntry> _entries = const [];
  final Map<String, List<Chapter>> _chaptersByKey = {};
  final Map<String, String> _resolvedCoverPaths = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_initDirectory());
  }

  Future<void> _initDirectory() async {
    try {
      Directory dir;
      if (widget.initialDirectory != null) {
        dir = widget.initialDirectory!;
      } else {
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString(_dirPrefKey);
        if (saved != null && saved.trim().isNotEmpty) {
          dir = Directory(saved);
        } else {
          final docs = await getApplicationDocumentsDirectory();
          dir = Directory(p.join(docs.path, 'local_manga'));
        }
      }
      final cache = widget.initialDirectory != null
          ? Directory.systemTemp
          : await getTemporaryDirectory();
      _rootDir = dir;
      _cacheDir = cache;
      await _scan();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _scan() async {
    final dir = _rootDir;
    if (dir == null) return;
    if (mounted) setState(() => _loading = true);
    final source = LocalSource(rootDir: dir, cacheDir: _cacheDir);
    final feed = await source.discover();
    final map = <String, List<Chapter>>{};
    final covers = <String, String>{};
    for (final entry in feed.entries) {
      map[entry.key] = await source.chapters(entry);
      if (entry.coverUrl.isNotEmpty) {
        try {
          final file = File.fromUri(Uri.parse(entry.coverUrl));
          if (await file.exists()) {
            covers[entry.key] = file.path;
          }
        } catch (_) {}
      }
    }
    if (!mounted) return;
    setState(() {
      _source = source;
      _entries = feed.entries;
      _chaptersByKey
        ..clear()
        ..addAll(map);
      _resolvedCoverPaths
        ..clear()
        ..addAll(covers);
      _loading = false;
    });
  }

  Future<void> _pickFolder() async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Select local manga folder',
    );
    if (uri == null || !mounted) return;
    final picked = uri.isScheme('file') ? uri.toFilePath() : uri.path;
    if (picked.trim().isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_dirPrefKey, picked);
    _rootDir = Directory(picked);
    await _scan();
  }

  void _openChapterPicker(SourceEntry entry) {
    final source = _source;
    final chapters = _chaptersByKey[entry.key] ?? const <Chapter>[];
    if (source == null || chapters.isEmpty) return;

    unawaited(showKomaGlassSheet<void>(
      context: context,
      title: entry.title,
      subtitle:
          '${chapters.length} ${chapters.length == 1 ? 'chapter' : 'chapters'}',
      builder: (sheetCtx) => LayoutBuilder(
        builder: (ctx, constraints) {
          final maxH = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : 420.0;
          final height = (chapters.length * 56.0 + 12.0).clamp(56.0, maxH);
          return SizedBox(
            height: height,
            child: ListView.builder(
              primary: false,
              padding: const EdgeInsets.only(bottom: 12),
              itemCount: chapters.length,
              itemBuilder: (ctx, idx) {
                final ch = chapters[idx];
                return ListTile(
                  title: Text(
                    ch.title ?? ch.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ctx.komaText.bodyStrong,
                  ),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: ctx.komaColors.textMuted,
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ReaderScreen(
                          source: source,
                          entry: entry,
                          initialChapters: chapters,
                          initialChapterIndex: idx,
                        ),
                      ),
                    ));
                  },
                );
              },
            ),
          );
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            AppTopBar(
              title: 'Local manga',
              plainBack: true,
              actions: [
                IconButton(
                  tooltip: 'Choose folder',
                  icon: Icon(
                    Icons.folder_open_rounded,
                    color: colors.textPrimary,
                  ),
                  onPressed: _pickFolder,
                ),
                IconButton(
                  tooltip: 'Rescan folder',
                  icon: Icon(
                    Icons.refresh_rounded,
                    color: colors.textPrimary,
                  ),
                  onPressed: _scan,
                ),
              ],
            ),
            if (_rootDir != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _rootDir!.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.meta,
                  ),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _entries.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(32),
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
                                    Icons.folder_zip_outlined,
                                    size: 32,
                                    color: colors.textMuted,
                                  ),
                                ),
                                const SizedBox(height: 18),
                                Text(
                                  'No local manga found',
                                  style: context.komaText.subtitle,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Place series folders containing .cbz, .zip, or image chapter folders inside the selected directory.',
                                  textAlign: TextAlign.center,
                                  style: context.komaText.bodySmall,
                                ),
                                const SizedBox(height: 20),
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: colors.primary,
                                    foregroundColor: colors.onPrimary,
                                  ),
                                  onPressed: _pickFolder,
                                  icon: const Icon(Icons.folder_open_rounded,
                                      size: 18),
                                  label: const Text('Choose folder'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            8,
                            16,
                            MediaQuery.paddingOf(context).bottom + 24,
                          ),
                          itemCount: _entries.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, index) {
                            final entry = _entries[index];
                            final count =
                                _chaptersByKey[entry.key]?.length ?? 0;
                            final coverPath = _resolvedCoverPaths[entry.key];
                            return PressableScale(
                              onTap: () => _openChapterPicker(entry),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: context.komaHairline(
                                      Colors.white.withValues(alpha: 0.08),
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: SizedBox(
                                        width: 44,
                                        height: 64,
                                        child: coverPath != null
                                            ? Image.file(
                                                File(coverPath),
                                                fit: BoxFit.cover,
                                                cacheWidth: (44 *
                                                        MediaQuery
                                                            .devicePixelRatioOf(
                                                                context))
                                                    .round(),
                                              )
                                            : Container(
                                                color: colors.surfaceHigh,
                                                child: Icon(
                                                  Icons.book_outlined,
                                                  size: 22,
                                                  color: colors.textMuted,
                                                ),
                                              ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            entry.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: context.komaText.bodyStrong,
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '$count ${count == 1 ? 'chapter' : 'chapters'}',
                                            style: context.komaText.meta,
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      color: colors.textMuted,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
