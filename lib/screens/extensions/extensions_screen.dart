import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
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
  final TextEditingController _installedSearchController = TextEditingController();
  String _searchQuery = '';
  String _installedSearchQuery = '';
  String _selectedLang = 'all';

  List<MihonExtension> _discoverList = [];
  bool _loadingDiscover = false;
  String? _discoverError;
  int _discoverRequestGen = 0;
  bool _repoWarningExpanded = false;

  /// Multi-select set for batch uninstall on the Installed tab.
  final Set<String> _selectedInstalledPkgs = {};

  /// Repositories that failed to load, URL -> reason. Non-empty alongside a
  /// rendered list means partial results (one offline repo must not hide
  /// extensions from healthy repositories).
  Map<String, String> _repoErrors = const {};

  bool _updatingAll = false;
  bool _updateAllCancelled = false;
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
    final eligible = updates
        .where((e) => e.apk != null && !_service.isInstalling(e.pkg))
        .toList();
    if (_updatingAll || eligible.isEmpty) return;
    setState(() {
      _updatingAll = true;
      _updateAllCancelled = false;
      _updateAllDone = 0;
      _updateAllTotal = eligible.length;
    });
    unawaited(HapticFeedback.lightImpact());

    int successCount = 0;
    final failed = <MihonExtension>[];
    var nextIndex = 0;
    const maxConcurrency = 3;

    await _service.runBatchInstall(() async {
      Future<void> worker() async {
        while (true) {
          if (_updateAllCancelled || !mounted) return;
          final idx = nextIndex++;
          if (idx >= eligible.length) return;
          final ext = eligible[idx];
          final ok = await _service.installFromUrl(ext.apk!, ext.pkg);
          if (ok) {
            successCount++;
          } else if (!_updateAllCancelled) {
            failed.add(ext);
          }
          if (mounted) {
            setState(() => _updateAllDone++);
          }
        }
      }

      await Future.wait([
        for (var i = 0; i < maxConcurrency && i < eligible.length; i++) worker(),
      ]);
    });

    if (mounted) {
      final wasCancelled = _updateAllCancelled;
      setState(() {
        _updatingAll = false;
        _updateAllCancelled = false;
        _updateAllDone = 0;
        _updateAllTotal = 0;
      });
      if (_service.pendingUpdateCount == 0) {
        unawaited(UpdateNotificationService.instance.cancelExtensionUpdates());
      }
      final message = wasCancelled
          ? 'Cancelled ($successCount of ${eligible.length} updated)'
          : 'Updated $successCount of ${eligible.length} extensions';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
            action: (!wasCancelled && failed.isNotEmpty)
                ? SnackBarAction(
                    label: 'Retry failed',
                    onPressed: () => unawaited(_updateAll(failed)),
                  )
                : null,
          ),
        );
    }
  }

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? MihonExtensionService.instance;
    if (_service.enabledLanguages.length == 1) {
      _selectedLang = _service.enabledLanguages.first;
    }
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 1).toInt(),
    );
    _service.addListener(_onServiceChanged);
    unawaited(UpdateNotificationService.instance.cancelExtensionUpdates());
    // Cold boot skips local-APK icon decoding; load icons lazily when this
    // screen opens if any installed extension still lacks decoded icon bytes.
    if (_service.installed.any((e) => e.iconBytes == null)) {
      unawaited(_service.loadInstalled(includeIcons: true));
    }
    _loadDiscover();
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    _tabController.dispose();
    _searchController.dispose();
    _installedSearchController.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) {
      final installedPkgs = _service.installed.map((e) => e.pkg).toSet();
      _selectedInstalledPkgs.removeWhere((p) => !installedPkgs.contains(p));
      if (_discoverList.isNotEmpty) {
        _discoverList = _discoverList.map((e) {
          final isInst = installedPkgs.contains(e.pkg);
          return e.isInstalled == isInst ? e : e.copyWith(isInstalled: isInst);
        }).toList();
      }
      setState(() {});
    }
  }

  Future<void> _loadDiscover({bool forceRefresh = false}) async {
    final gen = ++_discoverRequestGen;
    if (forceRefresh) {
      _service.invalidateRepositoryCache();
    }
    setState(() {
      _loadingDiscover = _discoverList.isEmpty;
      _discoverError = null;
    });
    try {
      final result = await _service.fetchRepository();
      if (!mounted || gen != _discoverRequestGen) return;
      setState(() {
        _discoverList = result.extensions;
        _repoErrors = result.errors;
        _discoverError = result.extensions.isEmpty && result.errors.isNotEmpty
            ? 'Could not load any extension repository.\n'
                '${_describeRepoErrors(result.errors)}'
            : null;
        _loadingDiscover = false;
      });
    } catch (e) {
      if (mounted && gen == _discoverRequestGen) {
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
                                final normalized =
                                    normalizeRepoUrl(url) ?? url.trim();
                                final extCount =
                                    _service.repoExtensionCounts[normalized];
                                final repoError =
                                    _service.repoLastErrors[normalized];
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
                                            if (repoError != null) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                repoError,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: context.komaText.meta
                                                    .copyWith(
                                                  color: AppColors.danger,
                                                ),
                                              ),
                                            ] else if (extCount != null) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                '$extCount extensions',
                                                style: context.komaText.meta
                                                    .copyWith(
                                                  color: colors.textMuted,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      if (repos.length > 1) ...[
                                        IconButton(
                                          icon: Icon(
                                            Icons.arrow_upward_rounded,
                                            size: 17,
                                            color: index == 0
                                                ? colors.textMuted
                                                    .withValues(alpha: 0.3)
                                                : colors.textMuted,
                                          ),
                                          tooltip: 'Move up',
                                          constraints:
                                              const BoxConstraints.tightFor(
                                            width: 32,
                                            height: 32,
                                          ),
                                          padding: EdgeInsets.zero,
                                          onPressed: index == 0
                                              ? null
                                              : () async {
                                                  await _service
                                                      .reorderRepositories(
                                                    index,
                                                    index - 1,
                                                  );
                                                  if (!ctx.mounted) return;
                                                  changed = true;
                                                  setSheetState(() {});
                                                },
                                        ),
                                        IconButton(
                                          icon: Icon(
                                            Icons.arrow_downward_rounded,
                                            size: 17,
                                            color: index == repos.length - 1
                                                ? colors.textMuted
                                                    .withValues(alpha: 0.3)
                                                : colors.textMuted,
                                          ),
                                          tooltip: 'Move down',
                                          constraints:
                                              const BoxConstraints.tightFor(
                                            width: 32,
                                            height: 32,
                                          ),
                                          padding: EdgeInsets.zero,
                                          onPressed: index == repos.length - 1
                                              ? null
                                              : () async {
                                                  await _service
                                                      .reorderRepositories(
                                                    index,
                                                    index + 2,
                                                  );
                                                  if (!ctx.mounted) return;
                                                  changed = true;
                                                  setSheetState(() {});
                                                },
                                        ),
                                      ],
                                      IconButton(
                                        icon: Icon(
                                          Icons.copy_rounded,
                                          size: 17,
                                          color: colors.textMuted,
                                        ),
                                        tooltip: 'Copy repository URL',
                                        constraints:
                                            const BoxConstraints.tightFor(
                                          width: 32,
                                          height: 32,
                                        ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () {
                                          unawaited(
                                            Clipboard.setData(
                                              ClipboardData(text: url),
                                            ),
                                          );
                                          ScaffoldMessenger.of(context)
                                            ..hideCurrentSnackBar()
                                            ..showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'Copied repository URL',
                                                ),
                                                behavior:
                                                    SnackBarBehavior.floating,
                                              ),
                                            );
                                        },
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 19,
                                          color: AppColors.danger,
                                        ),
                                        tooltip: 'Remove repository',
                                        constraints:
                                            const BoxConstraints.tightFor(
                                          width: 34,
                                          height: 34,
                                        ),
                                        padding: EdgeInsets.zero,
                                        onPressed: () async {
                                          final confirmed =
                                              await showKomaGlassDialog<bool>(
                                            context: ctx,
                                            title: 'Remove repository?',
                                            content: Text(
                                              'Remove $displayName? Already installed extensions stay installed.',
                                              style: context.komaText.bodySmall
                                                  .copyWith(
                                                color: colors.textMuted,
                                              ),
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(ctx, false),
                                                child: const Text('Cancel'),
                                              ),
                                              FilledButton(
                                                style: FilledButton.styleFrom(
                                                  backgroundColor:
                                                      AppColors.danger,
                                                  foregroundColor: Colors.white,
                                                ),
                                                onPressed: () =>
                                                    Navigator.pop(ctx, true),
                                                child: const Text('Remove'),
                                              ),
                                            ],
                                          );
                                          if (confirmed != true ||
                                              !ctx.mounted) {
                                            return;
                                          }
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
      unawaited(_loadDiscover(forceRefresh: true));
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

    final q = _installedSearchQuery.trim().toLowerCase();
    final filteredInstalled = q.isEmpty
        ? installed
        : installed.where((ext) {
            return ext.displayName.toLowerCase().contains(q) ||
                ext.pkg.toLowerCase().contains(q) ||
                ext.sources.any((s) => s.name.toLowerCase().contains(q));
          }).toList();
    final pendingUpdates =
        filteredInstalled.where((e) => e.hasUpdate && e.apk != null).toList();
    final upToDate =
        filteredInstalled.where((e) => !(e.hasUpdate && e.apk != null)).toList();

    final rows = <Widget>[];
    if (pendingUpdates.isNotEmpty) {
      rows.add(_buildUpdateNotificationBanner(pendingUpdates, colors));
      rows.add(const SizedBox(height: 14));
      if (upToDate.isNotEmpty) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Text('UPDATES AVAILABLE', style: context.komaText.eyebrow),
          ),
        );
      }
      for (int i = 0; i < pendingUpdates.length; i++) {
        rows.add(_buildInstalledCard(pendingUpdates[i], colors));
        if (i < pendingUpdates.length - 1) rows.add(const SizedBox(height: 12));
      }
      if (upToDate.isNotEmpty) {
        rows.add(const SizedBox(height: 18));
        rows.add(
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Text('INSTALLED', style: context.komaText.eyebrow),
          ),
        );
      }
    }
    for (int i = 0; i < upToDate.length; i++) {
      rows.add(_buildInstalledCard(upToDate[i], colors));
      if (i < upToDate.length - 1) rows.add(const SizedBox(height: 12));
    }

    return Column(
      children: [
        if (_selectedInstalledPkgs.isNotEmpty)
          Container(
            margin: const EdgeInsets.fromLTRB(20, 8, 20, 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surfaceHigh.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Text(
                  '${_selectedInstalledPkgs.length} selected',
                  style: context.komaText.bodySmallStrong,
                ),
                const Spacer(),
                TextButton(
                  onPressed: () =>
                      setState(() => _selectedInstalledPkgs.clear()),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 4),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: _uninstallSelectedBatch,
                  child: const Text('Uninstall'),
                ),
              ],
            ),
          )
        else if (installed.length > 3 || _installedSearchQuery.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
            child: Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: colors.surfaceHigh.withValues(alpha: 0.25),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.search_rounded, size: 18, color: colors.textMuted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('extensions_installed_search_field'),
                      controller: _installedSearchController,
                      style: context.komaText.bodySmall,
                      decoration: InputDecoration(
                        hintText: 'Filter installed extensions...',
                        hintStyle: context.komaText.meta,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                      onChanged: (v) =>
                          setState(() => _installedSearchQuery = v),
                    ),
                  ),
                  if (_installedSearchQuery.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        _installedSearchController.clear();
                        setState(() => _installedSearchQuery = '');
                      },
                      child: Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: colors.textMuted,
                      ),
                    ),
                ],
              ),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              await _service.loadInstalled();
              await _loadDiscover(forceRefresh: true);
            },
            child: rows.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      const SizedBox(height: 100),
                      Center(
                        child: Text(
                          'No installed extensions match "$q"',
                          style: context.komaText.bodySmall,
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                    itemCount: rows.length,
                    itemBuilder: (_, index) => rows[index],
                  ),
          ),
        ),
      ],
    );
  }

  Future<void> _uninstallSelectedBatch() async {
    final pkgs = _selectedInstalledPkgs.toList();
    if (pkgs.isEmpty) return;
    final colors = context.komaColors;
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Uninstall ${pkgs.length} extensions?',
      content: Text(
        'Selected extensions will be removed. Your library and reading progress stay untouched.',
        style: context.komaText.bodySmall.copyWith(color: colors.textMuted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Uninstall'),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    var removed = 0;
    for (final pkg in pkgs) {
      if (await _service.uninstall(pkg)) removed++;
    }
    if (!mounted) return;
    setState(() => _selectedInstalledPkgs.clear());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Uninstalled $removed of ${pkgs.length} extensions'),
        behavior: SnackBarBehavior.floating,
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
            onTap: _updatingAll
                ? () {
                    setState(() => _updateAllCancelled = true);
                    _service.cancelAllInstalls();
                  }
                : () => _updateAll(pendingUpdates),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: _updatingAll ? colors.surfaceHigh : colors.primary,
                borderRadius: BorderRadius.circular(20),
              ),
              child: _updatingAll
                  ? Text(
                      'Cancel',
                      style: TextStyle(
                        fontSize: KomaText.sizeLabel,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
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

  List<String> _allDiscoverLanguages() {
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
    return sorted;
  }

  Future<void> _showAllLanguagesSheet(List<String> allLangs) async {
    await showKomaGlassSheet<void>(
      context: context,
      title: 'Filter by language',
      builder: (sheetCtx) {
        final colors = sheetCtx.komaColors;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.55,
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: const Text('All languages'),
                trailing: _selectedLang == 'all'
                    ? Icon(Icons.check_rounded, color: colors.primary)
                    : null,
                onTap: () {
                  setState(() => _selectedLang = 'all');
                  Navigator.of(sheetCtx).pop();
                },
              ),
              for (final code in allLangs)
                ListTile(
                  title: Text(_formatLang(code)),
                  subtitle: Text(code.toUpperCase()),
                  trailing: _selectedLang == code
                      ? Icon(Icons.check_rounded, color: colors.primary)
                      : null,
                  onTap: () {
                    setState(() => _selectedLang = code);
                    Navigator.of(sheetCtx).pop();
                  },
                ),
            ],
          ),
        );
      },
    );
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
    final progressListenable = _service.downloadProgressFor(ext.pkg);
    final isSelected = _selectedInstalledPkgs.contains(ext.pkg);
    final inSelectionMode = _selectedInstalledPkgs.isNotEmpty;
    final isObsolete = _service.isObsolete(ext.pkg);
    return GestureDetector(
      onLongPress: () {
        unawaited(HapticFeedback.mediumImpact());
        setState(() {
          if (isSelected) {
            _selectedInstalledPkgs.remove(ext.pkg);
          } else {
            _selectedInstalledPkgs.add(ext.pkg);
          }
        });
      },
      child: PressableScale(
        onTap: inSelectionMode
            ? () {
                unawaited(HapticFeedback.selectionClick());
                setState(() {
                  if (isSelected) {
                    _selectedInstalledPkgs.remove(ext.pkg);
                  } else {
                    _selectedInstalledPkgs.add(ext.pkg);
                  }
                });
              }
            : () => _openExtensionInfo(ext),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isSelected
                ? colors.primary.withValues(alpha: 0.14)
                : colors.surface.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isSelected
                  ? colors.primary.withValues(alpha: 0.6)
                  : colors.surfaceHigh.withValues(alpha: 0.25),
            ),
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
                        if (isObsolete) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: colors.surfaceHigh,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'Obsolete',
                              style: TextStyle(
                                fontSize: KomaText.sizeEyebrow,
                                fontWeight: FontWeight.w700,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        ],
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
                if (progressListenable != null)
                  _buildCancellableProgress(ext.pkg, progressListenable, colors)
                else
                  PressableScale(
                    onTap: () => _installOrUpdate(ext),
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                        border: Border.all(
                            color: colors.primary.withValues(alpha: 0.4)),
                      ),
                      child: Icon(Icons.download_rounded,
                          size: 17, color: colors.primary),
                    ),
                  ),
              ],
              const SizedBox(width: 4),
              IconButton(
                icon: Icon(
                  inSelectionMode
                      ? (isSelected
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded)
                      : Icons.settings_outlined,
                  size: 20,
                  color: isSelected ? colors.primary : colors.textMuted,
                ),
                tooltip: inSelectionMode ? 'Select' : 'Settings',
                onPressed: inSelectionMode
                    ? () => setState(() {
                          if (isSelected) {
                            _selectedInstalledPkgs.remove(ext.pkg);
                          } else {
                            _selectedInstalledPkgs.add(ext.pkg);
                          }
                        })
                    : () => _openExtensionInfo(ext),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCancellableProgress(
    String pkg,
    ValueListenable<double> listenable,
    KomaColors colors,
  ) {
    return Tooltip(
      message: 'Tap to cancel download',
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          _service.cancelInstall(pkg);
        },
        child: SizedBox(
          width: 36,
          height: 36,
          child: ValueListenableBuilder<double>(
            valueListenable: listenable,
            builder: (_, progress, _) => Stack(
              alignment: Alignment.center,
              children: [
                if (progress > 0)
                  KomaCircularProgressIndicator(
                    value: progress,
                    size: 26,
                    strokeWidth: 2.4,
                    color: colors.primary,
                  )
                else
                  KomaMorphingLoader(
                    size: 24,
                    color: colors.primary,
                  ),
                Icon(
                  Icons.close_rounded,
                  size: 12,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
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
      // Enforce NSFW gate even when searching so 18+ extensions never leak
      // while "Show NSFW" is disabled.
      if (!_service.showNsfw && ext.isNsfw) return false;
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

    final installedByPkg = <String, MihonExtension>{
      for (final e in _service.installed) e.pkg: e,
    };
    final allLangs = _allDiscoverLanguages();
    final topLangs = allLangs.take(12).toList();
    if (_selectedLang != 'all' &&
        !topLangs.contains(_selectedLang) &&
        allLangs.contains(_selectedLang)) {
      topLangs.insert(0, _selectedLang);
    }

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
                    for (final code in topLangs) ...[
                      const SizedBox(width: 8),
                      _buildLangChip(code, _formatLang(code), colors),
                    ],
                    if (allLangs.length > 12) ...[
                      const SizedBox(width: 8),
                      PressableScale(
                        onTap: () => _showAllLanguagesSheet(allLangs),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surface.withValues(alpha: 0.8),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: colors.surfaceHigh.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Text(
                            'More…',
                            style: TextStyle(
                              fontSize: KomaText.sizeLabel,
                              fontWeight: FontWeight.w500,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ),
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
            onRefresh: () => _loadDiscover(forceRefresh: true),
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
                    final progressListenable =
                        _service.downloadProgressFor(ext.pkg);
                    final installedMatch = installedByPkg[ext.pkg];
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
                            _buildActionButton(
                              ext,
                              installedMatch,
                              progressListenable,
                              colors,
                            ),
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
                GestureDetector(
                  onTap: () => setState(
                    () => _repoWarningExpanded = !_repoWarningExpanded,
                  ),
                  child: Text(
                    _repoWarningExpanded
                        ? _describeRepoErrors(_repoErrors)
                        : _describeRepoErrors(_repoErrors)
                            .replaceAll('\n', '  -  '),
                    maxLines: _repoWarningExpanded ? null : 2,
                    overflow: _repoWarningExpanded
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: context.komaText.meta,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _loadDiscover(forceRefresh: true),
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

  Widget _buildActionButton(
    MihonExtension ext,
    MihonExtension? installedMatch,
    ValueListenable<double>? progressListenable,
    KomaColors colors,
  ) {
    if (progressListenable != null) {
      return _buildCancellableProgress(ext.pkg, progressListenable, colors);
    }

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
    if (ext.apk == null || _service.isInstalling(ext.pkg)) return;
    unawaited(HapticFeedback.lightImpact());

    final success = await _service.installFromUrl(ext.apk!, ext.pkg);

    if (mounted) {
      if (!success && _service.lastInstallCancelled) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Cancelled ${ext.displayName}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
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
          cacheWidth: 128,
          gaplessPlayback: true,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => _buildFallbackIcon(colors),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: CachedNetworkImage(
        imageUrl: ext.defaultIconUrl,
        cacheManager: KomaImageCaches.icons,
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
              cacheManager: KomaImageCaches.icons,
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
