import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../services/download_service.dart';
import '../../services/koma_image_caches.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/downloaded_manga_sheet.dart';
import '../backup/backup_screen.dart';
import 'local_manga_screen.dart';
import 'profile_list_widgets.dart';

/// Unified Data & storage screen: downloaded manga management, local archives,
/// cache breakdown & clearing, and `.tachibk` backup & restore.
class DataStorageScreen extends StatefulWidget {
  const DataStorageScreen({
    super.key,
    this.coverBytesLoader,
    this.readerBytesLoader,
    this.httpBytesLoader,
    this.onClearCovers,
    this.onClearReader,
    this.onClearHttp,
  });

  final Future<int> Function()? coverBytesLoader;
  final Future<int> Function()? readerBytesLoader;
  final Future<int> Function()? httpBytesLoader;
  final Future<void> Function()? onClearCovers;
  final Future<void> Function()? onClearReader;
  final Future<void> Function()? onClearHttp;

  @override
  State<DataStorageScreen> createState() => _DataStorageScreenState();
}

class _DataStorageScreenState extends State<DataStorageScreen> {
  int? _coverBytes;
  int? _readerBytes;
  int? _httpBytes;
  bool _clearingCovers = false;
  bool _clearingReader = false;
  bool _clearingHttp = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshCacheSizes());
  }

  Future<void> _refreshCacheSizes() async {
    final results = await Future.wait<int>([
      (widget.coverBytesLoader ?? KomaImageCaches.coverCacheBytes)(),
      (widget.readerBytesLoader ?? KomaImageCaches.readerCacheBytes)(),
      (widget.httpBytesLoader ?? MihonExtensionService.instance.getHttpCacheSize)(),
    ]);
    if (!mounted) return;
    setState(() {
      _coverBytes = results[0];
      _readerBytes = results[1];
      _httpBytes = results[2];
    });
  }

  String _cacheSubtitle(int? bytes, {String? suffix}) {
    if (bytes == null) return 'Calculating…';
    final label = bytes == 0 ? 'Empty' : '${formatStorageBytes(bytes)} cached';
    return suffix != null ? '$label • $suffix' : label;
  }

  void _showClearedSnackBar(String label) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(label),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _clearCovers() async {
    if (_clearingCovers) return;
    setState(() => _clearingCovers = true);
    try {
      await (widget.onClearCovers ?? KomaImageCaches.clearCovers)();
      await _refreshCacheSizes();
      if (mounted) _showClearedSnackBar('Cover cache cleared');
    } finally {
      if (mounted) setState(() => _clearingCovers = false);
    }
  }

  Future<void> _clearReader() async {
    if (_clearingReader) return;
    setState(() => _clearingReader = true);
    try {
      await (widget.onClearReader ?? KomaImageCaches.clearReaderPages)();
      await _refreshCacheSizes();
      if (mounted) _showClearedSnackBar('Reader image cache cleared');
    } finally {
      if (mounted) setState(() => _clearingReader = false);
    }
  }

  Future<void> _clearHttp() async {
    if (_clearingHttp) return;
    setState(() => _clearingHttp = true);
    try {
      await (widget.onClearHttp ??
          MihonExtensionService.instance.clearHttpAndPageCache)();
      await _refreshCacheSizes();
      if (mounted) _showClearedSnackBar('HTTP & page cache cleared');
    } finally {
      if (mounted) setState(() => _clearingHttp = false);
    }
  }

  String? _downloadedSummary(BuildContext context) {
    final downloads = context.read<DownloadService?>();
    if (downloads == null) return null;
    context.select<DownloadService?, (int, int)>(
      (d) => (d?.store.totalChapterCount ?? 0, d?.store.totalBytes ?? 0),
    );
    final store = downloads.store;
    final seriesCount = store.titles.values
        .where(
          (t) =>
              (t['chapters'] as Map<String, dynamic>? ?? const {}).isNotEmpty,
        )
        .length;
    final chapters = store.totalChapterCount;
    if (chapters == 0) return 'No downloaded manga';
    final seriesLabel = '$seriesCount series';
    final chapterLabel = '$chapters chapter${chapters == 1 ? '' : 's'}';
    return '$seriesLabel • $chapterLabel (${formatStorageBytes(store.totalBytes)})';
  }

  Widget _clearTrailing(BuildContext context, bool busy) {
    final colors = context.komaColors;
    if (busy) {
      return SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: colors.textMuted,
        ),
      );
    }
    return Text(
      'Clear',
      style: TextStyle(
        color: colors.primary,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final downloadSummary = _downloadedSummary(context);

    return Scaffold(
      backgroundColor: context.komaColors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const AppTopBar(title: 'Data & storage', plainBack: true),
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  20,
                  12,
                  20,
                  MediaQuery.paddingOf(context).bottom + 32,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ProfileSectionGroup(
                      label: 'Storage',
                      children: [
                        if (downloadSummary != null) ...[
                          ProfileListTile(
                            icon: Icons.download_for_offline_outlined,
                            title: 'Downloaded manga',
                            subtitle: downloadSummary,
                            onTap: () => showDownloadedMangaSheet(context),
                          ),
                          const ProfileListDivider(),
                        ],
                        ProfileListTile(
                          icon: Icons.folder_zip_outlined,
                          title: 'Local manga',
                          subtitle: 'Read .cbz, .zip, and local folders',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const LocalMangaScreen(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    ProfileSectionGroup(
                      label: 'Cache',
                      children: [
                        ProfileListTile(
                          icon: Icons.photo_library_outlined,
                          title: 'Clear cover cache',
                          subtitle: _cacheSubtitle(_coverBytes),
                          trailing: _clearTrailing(context, _clearingCovers),
                          onTap: _clearingCovers ? null : _clearCovers,
                        ),
                        const ProfileListDivider(),
                        ProfileListTile(
                          icon: Icons.collections_outlined,
                          title: 'Clear reader cache',
                          subtitle: _cacheSubtitle(_readerBytes),
                          trailing: _clearTrailing(context, _clearingReader),
                          onTap: _clearingReader ? null : _clearReader,
                        ),
                        const ProfileListDivider(),
                        ProfileListTile(
                          icon: Icons.cached_rounded,
                          title: 'Clear HTTP & page cache',
                          subtitle: _cacheSubtitle(
                            _httpBytes,
                            suffix: 'Extension responses & page lists',
                          ),
                          trailing: _clearTrailing(context, _clearingHttp),
                          onTap: _clearingHttp ? null : _clearHttp,
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    ProfileSectionGroup(
                      label: 'Backup',
                      children: [
                        ProfileListTile(
                          icon: Icons.backup_rounded,
                          title: 'Backup & restore',
                          subtitle: 'Export or restore your library',
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const BackupScreen(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
