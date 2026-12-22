import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../services/koma_image_caches.dart';
import '../../services/mihon/mihon_extension_model.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_repo_url.dart';
import '../../services/update_notification_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/koma_morphing_loader.dart';
import '../../widgets/pressable.dart';
import 'extension_info_screen.dart';

/// Screen allowing users to browse, install, and manage community manga
/// extensions powered by real Tachiyomi / Mihon APKs.
class ExtensionsScreen extends StatefulWidget {
  final MihonExtensionService? service;

  /// Test seam over the platform APK picker: resolves to the chosen file's
  /// path, or null when the user cancelled. Mirrors `BackupFileIO.pickBackupPath`
  /// so widget tests never touch a real platform dialog.
  final Future<String?> Function()? pickApkPath;

  /// Tab to open on: 0 = Installed, 1 = Discover.
  ///
  /// A deep link lands on Discover, because that is where a just-added
  /// repository's extensions appear.
  final int initialTab;

  const ExtensionsScreen({
    super.key,
    this.service,
    this.pickApkPath,
    this.initialTab = 0,
  });

  @override
  State<ExtensionsScreen> createState() => _ExtensionsScreenState();
}

class _ExtensionsScreenState extends State<ExtensionsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final MihonExtensionService _service;

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _searchQuery = '';
  String _selectedLang = 'all';

  List<MihonExtension> _discoverList = [];
  bool _loadingDiscover = false;
  String? _discoverError;

  /// Repositories that failed to load, URL -> reason. Non-empty alongside a
  /// rendered list means partial results (one offline repo must not hide
  /// extensions from healthy repositories).
  Map<String, String> _repoErrors = const {};

  final Map<String, double> _downloadProgress = {};
  bool _updatingAll = false;
  int _updateAllDone = 0;
  int _updateAllTotal = 0;

  Future<void> _openExtensionInfo(MihonExtension ext) async {
    unawaited(HapticFeedback.lightImpact());
    final uninstalled = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => ExtensionInfoScreen(extension: ext, service: _service),
      ),
    );
    if (uninstalled == true && mounted) {
      _onServiceChanged();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Uninstalled ${ext.displayName}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _updateAll(List<MihonExtension> updates) async {
    if (_updatingAll || updates.isEmpty) return;
    setState(() {
      _updatingAll = true;
      _updateAllDone = 0;
      _updateAllTotal = updates.length;
    });
    unawaited(HapticFeedback.lightImpact());

    int successCount = 0;
    for (int i = 0; i < updates.length; i++) {
      final ext = updates[i];
      if (ext.apk == null) continue;
      if (mounted) {
        setState(() {
          _updateAllDone = i + 1;
          _downloadProgress[ext.pkg] = 0.0;
        });
      }
      final ok = await _service.installFromUrl(
        ext.apk!,
        ext.pkg,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress[ext.pkg] = p);
        },
      );
      if (ok) successCount++;
      if (mounted) setState(() => _downloadProgress.remove(ext.pkg));
    }

    if (mounted) {
      setState(() {
        _updatingAll = false;
        _updateAllDone = 0;
        _updateAllTotal = 0;
      });
      unawaited(
        _service.fetchRepository().then((result) {
          if (!mounted) return;
          setState(() {
            _discoverList = result.extensions;
            _repoErrors = result.errors;
          });
        }).catchError((_) {}),
      );
      if (_service.pendingUpdateCount == 0) {
        unawaited(UpdateNotificationService.instance.cancelExtensionUpdates());
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Updated $successCount of ${updates.length} extensions'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? MihonExtensionService.instance;
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1).toInt(),
    );
    _service.addListener(_onServiceChanged);
    _searchFocusNode.addListener(_onFocusChanged);
    unawaited(UpdateNotificationService.instance.cancelExtensionUpdates());
    // Cold boot skips local-APK icon decoding; load icons lazily when this
    // screen opens if any installed extension still lacks decoded icon bytes.
    if (_service.installed.any((e) => e.iconBytes == null)) {
      unawaited(_service.loadInstalled(includeIcons: true));
    }
    _loadDiscover();
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    _searchFocusNode.removeListener(_onFocusChanged);
    _searchFocusNode.dispose();
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) {
      final installedPkgs = _service.installed.map((e) => e.pkg).toSet();
      if (_discoverList.isNotEmpty) {
        _discoverList = _discoverList.map((e) {
          final isInst = installedPkgs.contains(e.pkg);
          return e.copyWith(isInstalled: isInst);
        }).toList();
      }
      setState(() {});
    }
  }

  Future<void> _loadDiscover() async {
    setState(() {
      _loadingDiscover = true;
      _discoverError = null;
    });
    try {
      final result = await _service.fetchRepository();
      if (!mounted) return;
      setState(() {
        _discoverList = result.extensions;
        _repoErrors = result.errors;
        // Partial results render normally; the banner below the tabs names the
        // repo that failed. Only "nothing at all" takes over the whole tab.
        _discoverError = result.extensions.isEmpty && result.errors.isNotEmpty
            ? 'Could not load any extension repository.\n'
                '${_describeRepoErrors(result.errors)}'
            : null;
        _loadingDiscover = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _discoverError = 'Could not load extensions repository: $e';
          _loadingDiscover = false;
        });
      }
    }
  }

  static String _repoHost(String url) {
    final host = Uri.tryParse(url)?.host;
    return host == null || host.isEmpty ? url : host;
  }

  static String _describeRepoErrors(Map<String, String> errors) => errors.entries
      .map((e) => '${_repoHost(e.key)}: ${e.value}')
      .join('\n');

  Future<void> _pickAndInstallApk() async {
    unawaited(HapticFeedback.selectionClick());
    try {
      final path = widget.pickApkPath != null
          ? await widget.pickApkPath!()
          : await _pickApkFromDevice();
      if (!mounted) return;
      // Cancelling is a real outcome: say so instead of doing nothing at all.
      if (path == null || path.isEmpty) {
        _showInstallOutcome('No APK selected');
        return;
      }
      final confirmed = await _confirmLocalApkInstall(path);
      if (confirmed != true || !mounted) return;

      final success = await _service.installFromFile(path);
      if (!mounted) return;
      final reason = _service.lastInstallError;
      _showInstallOutcome(
        success
            ? 'Extension installed successfully'
            : (reason != null && reason.isNotEmpty
                ? 'Failed to install ${_fileName(path)}: $reason'
                : 'Failed to install ${_fileName(path)}'),
      );
    } catch (e) {
      if (!mounted) return;
      _showInstallOutcome('Error picking APK: $e');
    }
  }

  /// Basename across POSIX and Windows separators; content URIs fall through
  /// unchanged so the message still names something.
  static String _fileName(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isEmpty || parts.last.isEmpty ? path : parts.last;
  }

  /// file_picker 13: `FilePicker.pickFiles` is a static returning the picked
  /// files directly; an empty list means the user cancelled.
  ///
  /// Deliberately NOT filtered to extension `.apk`: Android filters custom
  /// types by MIME, and several pickers report sideloaded APKs as
  /// `application/octet-stream` (Mihon whitelists exactly that type for this
  /// reason), so a MIME filter can hide the very file the user came to pick.
  /// Any picked path is passed to the native installer, which validates it,
  /// and a non-APK surfaces as a named failure.
  Future<String?> _pickApkFromDevice() async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return null;
    return files.first.path;
  }

  void _showInstallOutcome(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _showManageReposSheet() async {
    final controller = TextEditingController();
    var changed = false;
    String? inputError;
    // Resolve real repository names/logos for any repos missing cached metadata.
    unawaited(_service.refreshMissingRepoMetadata());
    try {
      await showKomaSheetModal<void>(
        context: context,
        builder: (sheetCtx) {
          final colors = sheetCtx.komaColors;
          return StatefulBuilder(
            builder: (ctx, setSheetState) {
              return ListenableBuilder(
                listenable: _service,
                builder: (ctx, _) {
                  final repos = _service.repositories;
                  final borderColor = inputError != null
                      ? AppColors.danger
                      : colors.textMuted.withValues(alpha: 0.28);
                  final focusedBorderColor =
                      inputError != null ? AppColors.danger : colors.primary;
                  return KomaGlassSheet(
                    title: 'Extension Repositories',
                    subtitle: '${repos.length} configured',
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
                    avoidKeyboard: true,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: controller,
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontSize: 13.5,
                                  ),
                                  onChanged: (_) {
                                    if (inputError != null) {
                                      setSheetState(() => inputError = null);
                                    }
                                  },
                                  decoration: InputDecoration(
                                    hintText: 'https://.../raw/repo/index.pb',
                                    hintStyle: TextStyle(
                                      color: colors.textMuted,
                                      fontSize: 13,
                                    ),
                                    isDense: true,
                                    filled: true,
                                    fillColor: colors.surfaceHigh
                                        .withValues(alpha: 0.35),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(
                                        color: borderColor,
                                        width: 1,
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(
                                        color: borderColor,
                                        width: 1,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(
                                        color: focusedBorderColor,
                                        width: 1.5,
                                      ),
                                    ),
                                    errorBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(
                                        color: AppColors.danger,
                                        width: 1.5,
                                      ),
                                    ),
                                    focusedErrorBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(
                                        color: AppColors.danger,
                                        width: 1.5,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 40),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onPressed: () async {
                                  final url = controller.text.trim();
                                  if (url.isEmpty) return;
                                  if (normalizeRepoUrl(url) == null) {
                                    setSheetState(
                                      () => inputError =
                                          'Enter a valid http(s) repository URL.',
                                    );
                                    return;
                                  }
                                  // addRepository validates and normalizes; report
                                  // rejection inline inside the sheet so it is not
                                  // hidden behind the modal or keyboard.
                                  final added = await _service.addRepository(url);
                                  if (!ctx.mounted) return;
                                  if (!added) {
                                    setSheetState(
                                      () => inputError =
                                          'That repository is already added.',
                                    );
                                    return;
                                  }
                                  inputError = null;
                                  controller.clear();
                                  changed = true;
                                  setSheetState(() {});
                                },
                                child: const Text('Add'),
                              ),
                            ],
                          ),
                          if (inputError != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              inputError!,
                              style: const TextStyle(
                                color: AppColors.danger,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),
                          Flexible(
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: repos.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, index) {
                                final url = repos[index];
                                final displayName =
                                    _service.repoDisplayName(url);
                                final iconUrl = _service.repoIconUrl(url);
                                return Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.surfaceHigh
                                        .withValues(alpha: 0.4),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      _RepoLogoAvatar(
                                        displayName: displayName,
                                        iconUrl: iconUrl,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              displayName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: context
                                                  .komaText.bodySmallStrong,
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              url,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: context.komaText.meta
                                                  .copyWith(
                                                color: colors.textMuted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 19,
                                          color: AppColors.danger,
                                        ),
                                        tooltip: 'Remove repository',
                                        onPressed: () async {
                                          await _service.removeRepository(url);
                                          if (!ctx.mounted) return;
                                          changed = true;
                                          setSheetState(() {});
                                        },
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      );
    } finally {
      controller.dispose();
    }

    if (changed && mounted) {
      unawaited(_loadDiscover());
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final installed = _service.installed;
    final pendingUpdateCount =
        installed.where((e) => e.hasUpdate && e.apk != null).length;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            AppTopBar(
              title: 'Extensions',
              plainBack: true,
              actions: [
                IconButton(
                  icon: const Icon(Icons.add_link_rounded, size: 22),
                  tooltip: 'Manage Repositories',
                  onPressed: _showManageReposSheet,
                ),
                IconButton(
                  icon: const Icon(Icons.file_open_rounded, size: 20),
                  tooltip: 'Install .apk from device',
                  onPressed: _pickAndInstallApk,
                ),
              ],
            ),
          // Material 3 Secondary Tab Bar
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: TabBar.secondary(
              controller: _tabController,
              dividerColor: context.komaHairline(
                Colors.white.withValues(alpha: 0.08),
              ),
              indicatorColor: colors.primary,
              indicatorWeight: 2.5,
              labelColor: colors.textPrimary,
              unselectedLabelColor: colors.textMuted,
              labelStyle: KomaText.bodySmallStrong.copyWith(
                fontWeight: FontWeight.w700,
              ),
              unselectedLabelStyle: KomaText.bodySmallStrong,
              tabs: [
                Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Installed (${installed.length})'),
                      if (pendingUpdateCount > 0) ...[
                        const SizedBox(width: 6),
                        Container(
                          key: const Key('extensions_installed_update_badge'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: colors.primary.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$pendingUpdateCount',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const Tab(text: 'Discover'),
              ],
            ),
          ),

          // Tab Content
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildInstalledTab(installed, colors),
                _buildDiscoverTab(colors),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  }

  // ----------------------------------------------------------- Installed Tab

  Widget _buildInstalledTab(List<MihonExtension> installed, KomaColors colors) {
    if (installed.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: colors.surfaceHigh.withValues(alpha: 0.3)),
                ),
                child: Icon(Icons.extension_off_rounded, size: 30, color: colors.textMuted),
              ),
              const SizedBox(height: 16),
              const Text(
                'No Extensions Installed',
                style: KomaText.subtitle,
              ),
              const SizedBox(height: 8),
              Text(
                'Browse community sources to add manga catalogs or install custom APKs.',
                textAlign: TextAlign.center,
                style: context.komaText.bodySmall,
              ),
              const SizedBox(height: 20),
              PressableScale(
                onTap: () {
                  unawaited(HapticFeedback.lightImpact());
                  _tabController.animateTo(1);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Text(
                    'Explore Community Sources',
                    style: TextStyle(
                      fontSize: KomaText.sizeBodySmall,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              // Local APK import used to live only in the app bar action, which
              // is invisible on an empty tab: offer it right where the user
              // lands when nothing is installed.
              PressableScale(
                onTap: _pickAndInstallApk,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: colors.surfaceHigh.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.file_upload_outlined, size: 15, color: colors.textPrimary),
                      const SizedBox(width: 7),
                      Text(
                        'Install .apk',
                        style: TextStyle(
                          fontSize: KomaText.sizeBodySmall,
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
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

    final pendingUpdates = installed.where((e) => e.hasUpdate && e.apk != null).toList();
    final upToDate = installed.where((e) => !(e.hasUpdate && e.apk != null)).toList();

    return RefreshIndicator(
      onRefresh: () async {
        await _service.loadInstalled();
        await _loadDiscover();
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
        if (pendingUpdates.isNotEmpty) ...[
          _buildUpdateNotificationBanner(pendingUpdates, colors),
          const SizedBox(height: 14),
          if (upToDate.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 8),
              child: Text(
                'UPDATES AVAILABLE',
                style: context.komaText.eyebrow,
              ),
            ),
          ],
          for (int i = 0; i < pendingUpdates.length; i++) ...[
            _buildInstalledCard(pendingUpdates[i], colors),
            if (i < pendingUpdates.length - 1) const SizedBox(height: 12),
          ],
          if (upToDate.isNotEmpty) ...[
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 8),
              child: Text(
                'INSTALLED',
                style: context.komaText.eyebrow,
              ),
            ),
          ],
        ],
        for (int i = 0; i < upToDate.length; i++) ...[
          _buildInstalledCard(upToDate[i], colors),
          if (i < upToDate.length - 1) const SizedBox(height: 12),
        ],
      ],
      ),
    );
  }

  Widget _buildUpdateNotificationBanner(
    List<MihonExtension> pendingUpdates,
    KomaColors colors, {
    EdgeInsetsGeometry margin = EdgeInsets.zero,
  }) {
    final count = pendingUpdates.length;
    final subtitleText = _updatingAll
        ? 'Updating $_updateAllDone of $_updateAllTotal...'
        : '$count extension${count == 1 ? '' : 's'} ready to update';

    return Container(
      key: const Key('extensions_update_notification_banner'),
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.primary.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(
            Icons.system_update_alt_rounded,
            size: 20,
            color: colors.textPrimary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Extension updates available',
                  style: KomaText.subtitle,
                ),
                const SizedBox(height: 2),
                Text(
                  subtitleText,
                  style: context.komaText.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          PressableScale(
            key: const Key('extensions_update_all_button'),
            onTap: _updatingAll ? null : () => _updateAll(pendingUpdates),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(20),
              ),
              child: _updatingAll
                  ? KomaMorphingLoader(
                      size: 14,
                      color: colors.onPrimary,
                    )
                  : Text(
                      'Update all',
                      style: TextStyle(
                        fontSize: KomaText.sizeLabel,
                        fontWeight: FontWeight.w700,
                        color: colors.onPrimary,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  List<String> _availableLanguages() {
    if (_discoverList.isEmpty) {
      return const ['en', 'es', 'pt-br', 'fr', 'ja'];
    }
    final counts = <String, int>{};
    for (final ext in _discoverList) {
      final code = ext.lang.trim().toLowerCase();
      if (code.isEmpty || code == 'all' || code == 'multi') continue;
      counts[code] = (counts[code] ?? 0) + 1;
    }
    final sorted = counts.keys.toList()
      ..sort((a, b) {
        if (a == 'en') return -1;
        if (b == 'en') return 1;
        final cmp = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
    return sorted.take(12).toList();
  }

  static String _formatLang(String lang) {
    if (lang.isEmpty || lang.toLowerCase() == 'all') return 'All';
    if (lang.toLowerCase() == 'multi') return 'Multi';
    switch (lang.toLowerCase()) {
      case 'en': return 'English';
      case 'es': return 'Spanish';
      case 'pt': case 'pt-br': return 'Portuguese';
      case 'fr': return 'French';
      case 'ja': return 'Japanese';
      case 'zh': case 'zh-hans': case 'zh-hant': return 'Chinese';
      case 'ko': return 'Korean';
      case 'id': return 'Indonesian';
      case 'ru': return 'Russian';
      case 'it': return 'Italian';
      case 'de': return 'German';
      case 'vi': return 'Vietnamese';
      case 'tr': return 'Turkish';
      case 'ar': return 'Arabic';
      case 'th': return 'Thai';
      case 'pl': return 'Polish';
      default: return lang.toUpperCase();
    }
  }

  Widget _buildInstalledCard(MihonExtension ext, KomaColors colors) {
    final progress = _downloadProgress[ext.pkg];
    return PressableScale(
      onTap: () => _openExtensionInfo(ext),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: colors.surfaceHigh.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            _buildExtensionIcon(ext, colors),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ext.displayName,
                    style: const TextStyle(
                      fontSize: KomaText.sizeSubtitle,
                      fontWeight: FontWeight.w700,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _service.repoLabelForExtension(ext),
                    style: context.komaText.meta,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          ext.apkSize != null && ext.apkSize! > 0
                              ? '${_formatLang(ext.lang)} • ${ext.versionName} • ${_formatBytes(ext.apkSize!)}'
                              : '${_formatLang(ext.lang)} • ${ext.versionName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.komaText.meta,
                        ),
                      ),
                      if (_buildWarningBadge(ext, colors) != null) ...[
                        const SizedBox(width: 6),
                        _buildWarningBadge(ext, colors)!,
                      ],
                    ],
                  ),
                  if (ext.hasLoadFailure || ext.sources.isEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.error_outline_rounded,
                            size: 12, color: AppColors.danger),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            ext.hasLoadFailure
                                ? 'Failed to load sources'
                                : 'No sources available',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: KomaText.sizeBodySmall,
                              fontWeight: FontWeight.w600,
                              color: AppColors.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (ext.hasUpdate && ext.apk != null) ...[
              const SizedBox(width: 8),
              if (progress != null)
                SizedBox(
                  width: 32,
                  height: 32,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: progress > 0
                        ? KomaCircularProgressIndicator(
                            value: progress,
                            size: 20,
                            strokeWidth: 2.2,
                            color: colors.primary,
                          )
                        : KomaMorphingLoader(
                            size: 20,
                            color: colors.primary,
                          ),
                  ),
                )
              else
                PressableScale(
                  onTap: () => _installOrUpdate(ext),
                  child: Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                      border: Border.all(color: colors.primary.withValues(alpha: 0.4)),
                    ),
                    child: Icon(Icons.download_rounded, size: 17, color: colors.primary),
                  ),
                ),
            ],
            const SizedBox(width: 4),
            IconButton(
              icon: Icon(Icons.settings_outlined, size: 20, color: colors.textMuted),
              tooltip: 'Settings',
              onPressed: () => _openExtensionInfo(ext),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ Discover Tab

  Widget _buildDiscoverTab(KomaColors colors) {
    if (_loadingDiscover) {
      return Center(
        child: KomaMorphingLoader(
          size: 40,
          contained: true,
          color: colors.primary,
        ),
      );
    }

    if (_discoverError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off_rounded, size: 36, color: colors.textMuted),
              const SizedBox(height: 12),
              Text(
                _discoverError!,
                textAlign: TextAlign.center,
                style: context.komaText.bodySmall,
              ),
              const SizedBox(height: 16),
              PressableScale(
                onTap: _loadDiscover,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text('Retry', style: TextStyle(fontSize: KomaText.sizeBodySmall, fontWeight: FontWeight.bold, color: Colors.white)),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final query = _searchQuery.toLowerCase().trim();
    final filtered = _discoverList.where((ext) {
      if (!_service.showNsfw && ext.isNsfw && query.isEmpty) return false;
      if (_selectedLang != 'all') {
        final extLang = ext.lang.toLowerCase();
        final matchesExt = extLang == _selectedLang || extLang == 'all' || extLang == 'multi' || extLang.isEmpty;
        final matchesSource = ext.sources.any((s) {
          final sLang = s.lang.toLowerCase();
          return sLang == _selectedLang || sLang == 'all' || sLang == 'multi' || sLang.isEmpty;
        });
        if (query.isEmpty && !matchesExt && !matchesSource) return false;
      }
      if (query.isNotEmpty) {
        final nameMatch = ext.displayName.toLowerCase().contains(query);
        final pkgMatch = ext.pkg.toLowerCase().contains(query);
        final sourceMatch = ext.sources.any((s) => s.name.toLowerCase().contains(query));
        if (!nameMatch && !pkgMatch && !sourceMatch) return false;
      }
      return true;
    }).toList();

    final pendingUpdates = _service.installed
        .where((e) => e.hasUpdate && e.apk != null)
        .toList();

    return Column(
      children: [
        if (_repoErrors.isNotEmpty) _buildRepoWarning(colors),
        if (pendingUpdates.isNotEmpty)
          _buildUpdateNotificationBanner(
            pendingUpdates,
            colors,
            margin: const EdgeInsets.fromLTRB(20, 10, 20, 0),
          ),
        // Search & Language Chips
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Column(
            children: [
              Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: colors.surfaceHigh.withValues(alpha: 0.25),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.search_rounded,
                      size: 20,
                      color: colors.textMuted,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        style: context.komaText.body,
                        decoration: InputDecoration(
                          hintText: 'Search community extensions...',
                          hintStyle: context.komaText.bodySmall,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(vertical: 12),
                          isDense: true,
                        ),
                        onChanged: (text) => setState(() => _searchQuery = text),
                      ),
                    ),
                    if (_searchQuery.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                        child: Icon(Icons.close_rounded, size: 18, color: colors.textMuted),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildLangChip('all', 'All', colors),
                    for (final code in _availableLanguages()) ...[
                      const SizedBox(width: 8),
                      _buildLangChip(code, _formatLang(code), colors),
                    ],
                    const SizedBox(width: 8),
                    _buildNsfwChip(colors),
                  ],
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        Expanded(
          child: RefreshIndicator(
            onRefresh: _loadDiscover,
            child: filtered.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 120),
                      Center(
                        child: Text(
                          query.isEmpty ? 'No extensions found' : 'No extensions match "$query"',
                          style: context.komaText.bodySmall,
                        ),
                      ),
                    ],
                  )
                : ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final ext = filtered[index];
                    final progress = _downloadProgress[ext.pkg];
                    final installedMatch = _service.installed.where((e) => e.pkg == ext.pkg).firstOrNull;
                    final isInstalled = installedMatch != null;

                    return PressableScale(
                      onTap: isInstalled ? () => _openExtensionInfo(installedMatch) : null,
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colors.surface.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: colors.surfaceHigh.withValues(alpha: 0.2)),
                        ),
                        child: Row(
                          children: [
                            _buildExtensionIcon(ext, colors),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ext.displayName,
                                    style: const TextStyle(
                                      fontSize: KomaText.sizeSubtitle,
                                      fontWeight: FontWeight.w700,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _service.repoLabelForExtension(ext),
                                    style: context.komaText.meta,
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      Text(
                                        '${_formatLang(ext.lang)} • ${ext.versionName}',
                                        style: context.komaText.meta,
                                      ),
                                      if (_buildWarningBadge(ext, colors) != null) ...[
                                        const SizedBox(width: 6),
                                        _buildWarningBadge(ext, colors)!,
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            _buildActionButton(ext, progress, colors),
                          ],
                        ),
                      ),
                    );
                  },
                ),
          ),
        ),
      ],
    );
  }

  /// Names the repositories that failed while the rest of Discover keeps
  /// working, so a partial catalog never looks like the whole repo went down.
  Widget _buildRepoWarning(KomaColors colors) {
    const warning = Color(0xFFFFA000);
    final count = _repoErrors.length;
    return Container(
      key: const ValueKey('extensions_repo_warning'),
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
      decoration: BoxDecoration(
        color: warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded, size: 16, color: warning),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  count == 1
                      ? '1 repository could not be loaded'
                      : '$count repositories could not be loaded',
                  style: const TextStyle(
                    fontSize: KomaText.sizeLabel,
                    fontWeight: FontWeight.w700,
                    color: warning,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _describeRepoErrors(_repoErrors).replaceAll('\n', '  -  '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.komaText.meta,
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _loadDiscover,
            style: TextButton.styleFrom(
              minimumSize: Size.zero,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'Retry',
              style: TextStyle(
                fontSize: KomaText.sizeLabel,
                fontWeight: FontWeight.w700,
                color: colors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton(MihonExtension ext, double? progress, KomaColors colors) {
    if (progress != null) {
      return SizedBox(
        width: 36,
        height: 36,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: progress > 0
              ? KomaCircularProgressIndicator(
                  value: progress,
                  size: 24,
                  strokeWidth: 2.5,
                  color: colors.primary,
                )
              : KomaMorphingLoader(
                  size: 22,
                  color: colors.primary,
                ),
        ),
      );
    }

    final installedMatch = _service.installed.where((e) => e.pkg == ext.pkg).firstOrNull;
    final isInstalled = installedMatch != null;
    final hasUpdate = isInstalled &&
        (ext.versionCode > installedMatch.versionCode) &&
        _service.isUpdateAllowedFromRepo(ext.pkg, ext.apk);

    if (hasUpdate) {
      return PressableScale(
        onTap: () => _installOrUpdate(ext),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: colors.primary,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            'Update',
            style: TextStyle(
              fontSize: KomaText.sizeLabel,
              fontWeight: FontWeight.w700,
              color: colors.onPrimary,
            ),
          ),
        ),
      );
    }

    if (isInstalled) {
      return PressableScale(
        onTap: () => _openExtensionInfo(installedMatch),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: colors.surfaceHigh.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.surfaceHigh.withValues(alpha: 0.3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_rounded, size: 14, color: colors.primary),
              const SizedBox(width: 4),
              Text('Installed', style: TextStyle(fontSize: KomaText.sizeLabel, fontWeight: FontWeight.w600, color: colors.primary)),
            ],
          ),
        ),
      );
    }

    return PressableScale(
      onTap: () => _confirmAndInstall(ext),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: colors.primary.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.primary.withValues(alpha: 0.4)),
        ),
        child: Text('Install', style: TextStyle(fontSize: KomaText.sizeLabel, fontWeight: FontWeight.w700, color: colors.primary)),
      ),
    );
  }

  Future<bool?> _confirmLocalApkInstall(String path) {
    final colors = context.komaColors;
    final name = _fileName(path);
    return showKomaGlassDialog<bool>(
      context: context,
      title: 'Install local APK?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            style: context.komaText.bodyStrong.copyWith(color: colors.textPrimary),
          ),
          const SizedBox(height: 6),
          Text(
            'Local APK files are not verified against a repository signing key. Only install extensions you trust.',
            style: context.komaText.bodySmall.copyWith(
              color: colors.textMuted,
              height: 1.4,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Install'),
        ),
      ],
    );
  }

  Future<void> _confirmAndInstall(MihonExtension ext) async {
    if (ext.apk == null) return;
    unawaited(HapticFeedback.selectionClick());
    final colors = context.komaColors;
    final warningBadge = _buildWarningBadge(ext, colors);

    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Install extension?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _buildExtensionIcon(ext, colors),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            ext.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.komaText.bodyStrong.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                        if (warningBadge != null) ...[
                          const SizedBox(width: 6),
                          warningBadge,
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_service.repoLabelForExtension(ext)} · ${_formatLang(ext.lang)} · ${ext.versionName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.komaText.meta.copyWith(color: colors.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'This extension package will be downloaded and loaded inside Koma.',
            style: context.komaText.bodySmall.copyWith(
              color: colors.textMuted,
              height: 1.4,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Install'),
        ),
      ],
    );

    if (confirmed == true && mounted) {
      await _installOrUpdate(ext);
    }
  }

  Future<void> _installOrUpdate(MihonExtension ext) async {
    if (ext.apk == null) return;
    unawaited(HapticFeedback.lightImpact());
    setState(() => _downloadProgress[ext.pkg] = 0.0);

    final success = await _service.installFromUrl(
      ext.apk!,
      ext.pkg,
      onProgress: (p) {
        if (mounted) setState(() => _downloadProgress[ext.pkg] = p);
      },
    );

    if (mounted) {
      setState(() => _downloadProgress.remove(ext.pkg));
      final reason = _service.lastInstallError;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            success
                ? 'Installed ${ext.displayName}'
                : (reason != null && reason.isNotEmpty
                    ? 'Failed to install ${ext.displayName}: $reason'
                    : 'Failed to install ${ext.displayName}'),
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      // Removed _loadDiscover() here. It previously wiped the list with a black loading spinner (_loadingDiscover = true).
      // _service already notifies listeners, which invokes _onServiceChanged() to update card state smoothly in-place.
    }
  }

  Widget _buildLangChip(String key, String label, KomaColors colors) {
    final isSelected = _selectedLang == key;
    return PressableScale(
      onTap: () {
        unawaited(HapticFeedback.selectionClick());
        setState(() => _selectedLang = key);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? colors.primary : colors.surface.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? colors.primary : colors.surfaceHigh.withValues(alpha: 0.25),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: KomaText.sizeLabel,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? Colors.white : colors.textMuted,
          ),
        ),
      ),
    );
  }

  Widget _buildNsfwChip(KomaColors colors) {
    final active = _service.showNsfw;
    const warningColor = AppColors.danger;
    return PressableScale(
      onTap: () {
        unawaited(HapticFeedback.selectionClick());
        _service.setShowNsfw(!active);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? warningColor.withValues(alpha: 0.18)
              : colors.surface.withValues(alpha: 0.8),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active
                ? warningColor.withValues(alpha: 0.55)
                : colors.surfaceHigh.withValues(alpha: 0.25),
            width: active ? 1.2 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.explicit_rounded,
              size: 14,
              color: active ? warningColor : colors.textMuted,
            ),
            const SizedBox(width: 4),
            Text(
              '18+',
              style: TextStyle(
                fontSize: KomaText.sizeLabel,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? warningColor : colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget? _buildWarningBadge(MihonExtension ext, KomaColors colors) {
    if (!ext.isNsfw && !ext.isMixed) return null;
    final isMixed = ext.isMixed;
    final badgeColor = isMixed ? const Color(0xFFFFA000) : AppColors.danger;
    final badgeText = isMixed ? 'Mixed' : '18+';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: badgeColor.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Text(
        badgeText,
        style: TextStyle(
          fontSize: KomaText.sizeEyebrow,
          fontWeight: FontWeight.w800,
          color: badgeColor,
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  Widget _buildExtensionIcon(MihonExtension ext, KomaColors colors) {
    if (ext.iconBytes != null && ext.iconBytes!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.memory(
          ext.iconBytes!,
          width: 40,
          height: 40,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => _buildFallbackIcon(colors),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: CachedNetworkImage(
        imageUrl: ext.defaultIconUrl,
        cacheManager: KomaImageCaches.covers,
        memCacheWidth: 128,
        memCacheHeight: 128,
        width: 40,
        height: 40,
        fit: BoxFit.contain,
        placeholder: (_, _) => _buildFallbackIcon(colors),
        errorWidget: (_, _, _) => _buildFallbackIcon(colors),
      ),
    );
  }

  Widget _buildFallbackIcon(KomaColors colors) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: colors.surfaceHigh.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(Icons.public_rounded, size: 22, color: colors.textMuted),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

/// Repository logo/avatar shown on rows inside the Extension Repositories
/// sheet. Loads the resolved repository icon (explicit `repo.json` icon,
/// GitHub owner avatar, or site favicon) and falls back to a neutral
/// monochrome monogram.
class _RepoLogoAvatar extends StatelessWidget {
  const _RepoLogoAvatar({
    required this.displayName,
    required this.iconUrl,
  });

  final String displayName;
  final String? iconUrl;

  static String _initialFor(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '';
    for (final rune in trimmed.runes) {
      final ch = String.fromCharCode(rune);
      if (RegExp(r'[A-Za-z0-9]').hasMatch(ch)) {
        return ch.toUpperCase();
      }
    }
    return trimmed.substring(0, 1).toUpperCase();
  }

  Widget _buildMonogramContent(KomaColors colors) {
    final initial = _initialFor(displayName);
    return Center(
      child: initial.isNotEmpty
          ? Text(
              initial,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            )
          : Icon(
              Icons.extension_outlined,
              size: 18,
              color: colors.textMuted,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final url = iconUrl?.trim();
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: colors.surfaceHigh,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colors.textMuted.withValues(alpha: 0.16),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: (url == null || url.isEmpty)
          ? _buildMonogramContent(colors)
          : CachedNetworkImage(
              imageUrl: url,
              cacheManager: KomaImageCaches.covers,
              width: 36,
              height: 36,
              fit: BoxFit.cover,
              memCacheWidth: 96,
              memCacheHeight: 96,
              placeholder: (_, _) => _buildMonogramContent(colors),
              errorWidget: (_, _, _) => _buildMonogramContent(colors),
            ),
    );
  }
}
