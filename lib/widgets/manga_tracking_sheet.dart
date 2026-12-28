/// Per-manga multi-tracker sheet letting readers link, update, and unlink
/// AniList, MyAnimeList, Kitsu, and MangaUpdates simultaneously for one title.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/tracker_provider.dart';
import '../screens/integrations/integrations_screen.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import '../tracker/tracker_models.dart';
import '../tracker/tracker_score_format.dart';
import '../tracker/tracker_service_id.dart';
import '../tracker/tracker_status.dart';
import 'cover_image.dart';
import 'glass/glass.dart';
import 'koma_expressive_progress.dart';
import 'koma_toast.dart';
import 'tracker_badge.dart';

Future<void> showMangaTrackingSheet(
  BuildContext context, {
  required String bookmarkKey,
  required String title,
}) {
  return showKomaGlassSheet<void>(
    context: context,
    title: 'Tracking',
    subtitle: title,
    isScrollControlled: true,
    builder: (sheetContext) => _MangaTrackingSheetBody(
      bookmarkKey: bookmarkKey,
      title: title,
    ),
  );
}

IconData _statusIcon(TrackerStatus status) => switch (status) {
      TrackerStatus.reading => Icons.auto_stories_rounded,
      TrackerStatus.completed => Icons.check_circle_outline_rounded,
      TrackerStatus.onHold => Icons.pause_circle_outline_rounded,
      TrackerStatus.dropped => Icons.cancel_outlined,
      TrackerStatus.planToRead => Icons.bookmark_border_rounded,
      TrackerStatus.repeating => Icons.replay_rounded,
    };

String _formatShortDate(DateTime d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

class _MangaTrackingSheetBody extends StatefulWidget {
  const _MangaTrackingSheetBody({
    required this.bookmarkKey,
    required this.title,
  });

  final String bookmarkKey;
  final String title;

  @override
  State<_MangaTrackingSheetBody> createState() =>
      _MangaTrackingSheetBodyState();
}

class _MangaTrackingSheetBodyState extends State<_MangaTrackingSheetBody> {
  TrackerServiceId? _searchingService;
  final _searchCtrl = TextEditingController();
  bool _searching = false;
  bool _binding = false;
  String? _searchError;
  List<TrackerSearchResult> _results = const [];

  TrackerProvider? _tracker;
  final Map<TrackerServiceId, Timer> _progressTimers = {};
  final Map<TrackerServiceId, int> _pendingProgress = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tracker = context.read<TrackerProvider>();
  }

  @override
  void dispose() {
    for (final timer in _progressTimers.values) {
      timer.cancel();
    }
    _progressTimers.clear();
    final tracker = _tracker;
    if (tracker != null && _pendingProgress.isNotEmpty) {
      final flushEntries = _pendingProgress.entries.toList();
      _pendingProgress.clear();
      for (final entry in flushEntries) {
        unawaited(
          tracker
              .updateTrackerEntry(
                service: entry.key,
                bookmarkKey: widget.bookmarkKey,
                progress: entry.value,
              )
              .catchError((_) => false),
        );
      }
    }
    _searchCtrl.dispose();
    super.dispose();
  }

  void _openSearch(TrackerServiceId service) {
    setState(() {
      _searchingService = service;
      _searchCtrl.text = widget.title;
      _results = const [];
      _searchError = null;
    });
    unawaited(_runSearch());
  }

  Future<void> _runSearch() async {
    final service = _searchingService;
    if (service == null) return;
    final query = _searchCtrl.text.trim();
    if (query.isEmpty) return;
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final tracker = context.read<TrackerProvider>();
      final hits = await tracker.searchTrackerManga(
        service,
        query,
        bookmarkKey: widget.bookmarkKey,
      );
      if (!mounted || _searchingService != service) return;
      setState(() {
        _results = hits;
        _searching = false;
      });
    } catch (_) {
      if (!mounted || _searchingService != service) return;
      setState(() {
        _searchError = 'Could not search ${service.displayName}. Try again.';
        _searching = false;
      });
    }
  }

  Future<void> _bind(TrackerSearchResult hit) async {
    if (_binding) return;
    setState(() => _binding = true);
    try {
      await context.read<TrackerProvider>().bindTrackerToBookmark(
            service: hit.service,
            bookmarkKey: widget.bookmarkKey,
            target: hit,
          );
      if (!mounted) return;
      setState(() {
        _searchingService = null;
        _results = const [];
        _binding = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _searchError = 'Could not link ${hit.service.displayName}.';
        _binding = false;
      });
    }
  }

  Future<void> _pickStatus(
    TrackerServiceId service,
    TrackerStatus current,
  ) async {
    final picked = await showKomaGlassSheet<TrackerStatus>(
      context: context,
      title: '${service.displayName} status',
      builder: (ctx) {
        final colors = ctx.komaColors;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final status in TrackerStatus.values)
                Material(
                  color: status == current
                      ? colors.primary.withValues(alpha: 0.12)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: Icon(
                      _statusIcon(status),
                      size: 20,
                      color: status == current
                          ? colors.primary
                          : colors.textMuted,
                    ),
                    title: Text(
                      trackerStatusLabel(status),
                      style: ctx.komaText.body.copyWith(
                        fontWeight: status == current
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: status == current
                            ? colors.primary
                            : colors.textPrimary,
                      ),
                    ),
                    trailing: status == current
                        ? Icon(
                            Icons.check_rounded,
                            size: 20,
                            color: colors.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(ctx).pop(status),
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    final tracker = context.read<TrackerProvider>();
    final ok = await tracker.updateTrackerEntry(
      service: service,
      bookmarkKey: widget.bookmarkKey,
      status: picked,
    );
    if (!ok && mounted) {
      showKomaToast(
        context,
        message: tracker.lastError ?? 'Could not update ${service.displayName}.',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  String _effectiveScoreFormat(
    TrackerServiceId service,
    TrackerMangaMapping mapping,
  ) =>
      mapping.scoreFormat == kScoreFormatPoint100
          ? defaultScoreFormatForTracker(service.id)
          : mapping.scoreFormat;

  Future<void> _pickScore(
    TrackerServiceId service,
    TrackerMangaMapping mapping,
  ) async {
    final format = _effectiveScoreFormat(service, mapping);
    final maxNative = maxNativeScoreForFormat(format);
    final divisions = scoreDivisionsForFormat(format);
    final useSlider = format == kScoreFormatPoint100 ||
        format == kScoreFormatPoint10Decimal ||
        format == kScoreFormatHalfStars;
    final initialNative = switch (format) {
      kScoreFormatPoint100 => mapping.score100.clamp(0.0, 100.0),
      kScoreFormatPoint10Decimal => (mapping.score100 / 10.0).clamp(0.0, 10.0),
      kScoreFormatHalfStars =>
        (((mapping.score100 / 10.0) * 2).round() / 2.0).clamp(0.0, 10.0),
      kScoreFormatPoint5 => (mapping.score100 / 20.0).round().toDouble(),
      kScoreFormatPoint3 => mapping.score100 <= 0
          ? 0.0
          : (mapping.score100 <= 35 ? 1.0 : (mapping.score100 <= 60 ? 2.0 : 3.0)),
      _ => (mapping.score100 / 10.0).round().toDouble(),
    };

    final picked = await showKomaGlassSheet<int>(
      context: context,
      title: '${service.displayName} score',
      builder: (ctx) {
        if (useSlider) {
          var draft = initialNative;
          return StatefulBuilder(
            builder: (ctx, setSheetState) {
              final colors = ctx.komaColors;
              final isDark = Theme.of(ctx).brightness == Brightness.dark;
              final preview100 = normalizeTrackerScore(draft, format);
              final label = preview100 <= 0
                  ? 'Unrated'
                  : formatTrackerScore(preview100, format);
              return Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        // Use surface (not surfaceHigh) so the badge separates
                        // cleanly from KomaGlassSheet's surfaceHigh backdrop.
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: ctx.komaHairline(
                            isDark
                                ? Colors.white.withValues(alpha: 0.10)
                                : Colors.black.withValues(alpha: 0.08),
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            preview100 > 0
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            size: 20,
                            color: preview100 > 0
                                ? colors.primary
                                : colors.textMuted,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            label,
                            style: ctx.komaText.title.copyWith(
                              color: colors.textPrimary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Slider(
                      value: draft.clamp(0.0, maxNative),
                      min: 0.0,
                      max: maxNative,
                      divisions: divisions,
                      onChanged: (v) => setSheetState(() => draft = v),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(0),
                          child: const Text('Clear'),
                        ),
                        const Spacer(),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(104, 44),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () =>
                              Navigator.of(ctx).pop(preview100.round()),
                          child: const Text('Save'),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          );
        }

        final maxInt = maxNative.round();
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 22),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var s = 0; s <= maxInt; s++)
                ChoiceChip(
                  label: Text(
                    s == 0
                        ? 'Unrated'
                        : formatTrackerScore(
                            normalizeTrackerScore(s.toDouble(), format),
                            format,
                          ),
                  ),
                  selected: s == initialNative.round(),
                  onSelected: (_) => Navigator.of(ctx).pop(
                    normalizeTrackerScore(s.toDouble(), format).round(),
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    final tracker = context.read<TrackerProvider>();
    final ok = await tracker.updateTrackerEntry(
      service: service,
      bookmarkKey: widget.bookmarkKey,
      score100: picked,
    );
    if (!ok && mounted) {
      showKomaToast(
        context,
        message: tracker.lastError ?? 'Could not update ${service.displayName}.',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _pickDate(
    TrackerServiceId service, {
    required bool isStart,
    DateTime? current,
  }) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(1970),
      lastDate: DateTime(now.year + 2),
      helpText: isStart
          ? '${service.displayName} start date'
          : '${service.displayName} finish date',
    );
    if (picked == null || !mounted) return;
    final tracker = context.read<TrackerProvider>();
    final ok = await tracker.updateTrackerEntry(
      service: service,
      bookmarkKey: widget.bookmarkKey,
      startedAt: isStart ? picked : null,
      completedAt: isStart ? null : picked,
    );
    if (!ok && mounted) {
      showKomaToast(
        context,
        message: tracker.lastError ?? 'Could not update ${service.displayName}.',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _togglePrivate(
    TrackerServiceId service,
    bool current,
  ) async {
    final tracker = context.read<TrackerProvider>();
    final ok = await tracker.updateTrackerEntry(
      service: service,
      bookmarkKey: widget.bookmarkKey,
      isPrivate: !current,
    );
    if (!ok && mounted) {
      showKomaToast(
        context,
        message: tracker.lastError ?? 'Could not update ${service.displayName}.',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _confirmUnlink(TrackerServiceId service) async {
    var deleteRemote = false;
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Unlink from ${service.displayName}?',
      content: StatefulBuilder(
        builder: (ctx, setDialogState) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Stops syncing "${widget.title}" with ${service.displayName}. '
              'Your ${service.displayName} account and other titles are unaffected.',
              style: ctx.komaText.bodySmall.copyWith(
                color: ctx.komaColors.textMuted,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 10),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: deleteRemote,
              onChanged: (v) =>
                  setDialogState(() => deleteRemote = v ?? false),
              title: Text(
                'Also delete this title from my ${service.displayName} list',
                style: ctx.komaText.body.copyWith(
                  color: ctx.komaColors.textPrimary,
                ),
              ),
              controlAffinity: ListTileControlAffinity.leading,
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.danger,
                  ),
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Unlink'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    _progressTimers.remove(service)?.cancel();
    _pendingProgress.remove(service);
    await context.read<TrackerProvider>().unlinkTrackerFromBookmark(
          service: service,
          bookmarkKey: widget.bookmarkKey,
          deleteRemote: deleteRemote,
        );
  }

  void _queueProgressUpdate(TrackerServiceId service, int next) {
    final clamped = next.clamp(0, 99999);
    final tracker = context.read<TrackerProvider>();
    // Update immediately in memory & local store for zero-lag stepping/typing.
    tracker.updateTrackerProgressOptimistic(
      service: service,
      bookmarkKey: widget.bookmarkKey,
      progress: clamped,
    );
    _pendingProgress[service] = clamped;
    _progressTimers.remove(service)?.cancel();
    _progressTimers[service] = Timer(
      const Duration(milliseconds: 550),
      () => unawaited(_flushProgressToRemote(service)),
    );
  }

  Future<void> _flushProgressToRemote(TrackerServiceId service) async {
    _progressTimers.remove(service)?.cancel();
    final target = _pendingProgress.remove(service);
    if (target == null) return;
    final tracker = _tracker;
    if (tracker == null) return;
    final ok = await tracker.updateTrackerEntry(
      service: service,
      bookmarkKey: widget.bookmarkKey,
      progress: target,
    );
    if (!ok && mounted) {
      showKomaToast(
        context,
        message: tracker.lastError ?? 'Could not update ${service.displayName}.',
        icon: Icons.error_outline_rounded,
      );
    }
  }

  Future<void> _openChapterInputModal(
    TrackerServiceId service,
    TrackerMangaMapping mapping,
  ) async {
    final entered = await showDialog<int>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.56),
      builder: (_) => _ChapterInputDialog(
        service: service,
        initialProgress: mapping.progress,
        totalChapters: mapping.mediaChapters,
      ),
    );
    if (entered == null || !mounted) return;
    _queueProgressUpdate(service, entered);
  }

  void _openIntegrations() {
    Navigator.of(context).pop();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const IntegrationsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tracker = context.watch<TrackerProvider>();
    final koma = context.komaColors;

    if (_searchingService != null) {
      final service = _searchingService!;
      return _SearchBindView(
        service: service,
        controller: _searchCtrl,
        searching: _searching,
        binding: _binding,
        error: _searchError,
        results: _results,
        onBack: () => setState(() => _searchingService = null),
        onSearch: _runSearch,
        onSelect: _bind,
      );
    }

    final connected = tracker.connectedTrackers;
    final linked = tracker.mappingsForBookmark(widget.bookmarkKey);
    final pendingServices =
        tracker.pendingAutoTrackServicesFor(widget.bookmarkKey);
    final linkedServices = <TrackerServiceId>[];
    final availableServices = <TrackerServiceId>[];

    for (final s in TrackerServiceId.values) {
      final isVisible = connected.contains(s) ||
          tracker.accountFor(s)?.connectionState ==
              TrackerConnectionState.reconnectNeeded ||
          linked.any((m) => TrackerServiceId.tryParse(m.tracker) == s);
      if (!isVisible) continue;
      if (tracker.mappingForTracker(widget.bookmarkKey, s) != null) {
        linkedServices.add(s);
      } else if (!pendingServices.contains(s)) {
        availableServices.add(s);
      }
    }

    if (linkedServices.isEmpty &&
        pendingServices.isEmpty &&
        availableServices.isEmpty) {
      final isDark = Theme.of(context).brightness == Brightness.dark;
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: koma.surface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: context.komaHairline(
                    isDark
                        ? Colors.white.withValues(alpha: 0.09)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
              ),
              child: Icon(Icons.sync_rounded, size: 26, color: koma.textMuted),
            ),
            const SizedBox(height: 14),
            Text(
              'No trackers connected',
              style: context.komaText.subtitle.copyWith(
                color: koma.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Connect AniList, MyAnimeList, Kitsu, or MangaUpdates to keep chapter progress, status, and ratings in sync.',
              textAlign: TextAlign.center,
              style: context.komaText.bodySmall.copyWith(
                color: koma.textMuted,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _openIntegrations,
              child: const Text('Open Integrations'),
            ),
          ],
        ),
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.74,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < linkedServices.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              () {
                final service = linkedServices[i];
                final mapping =
                    tracker.mappingForTracker(widget.bookmarkKey, service)!;
                final needsReconnect =
                    tracker.accountFor(service)?.connectionState ==
                        TrackerConnectionState.reconnectNeeded;
                return _LinkedTrackerCard(
                  service: service,
                  mapping: mapping,
                  sheetTitle: widget.title,
                  scoreFormat: _effectiveScoreFormat(service, mapping),
                  isConnected: tracker.isConnectedTo(service),
                  needsReconnect: needsReconnect,
                  syncPending:
                      tracker.isSyncPendingFor(widget.bookmarkKey, service),
                  onReconnect: _openIntegrations,
                  onStatusTap: () => _pickStatus(service, mapping.status),
                  onScoreTap: () => _pickScore(service, mapping),
                  onStartDateTap: () => _pickDate(
                    service,
                    isStart: true,
                    current: mapping.startedAt,
                  ),
                  onFinishDateTap: () => _pickDate(
                    service,
                    isStart: false,
                    current: mapping.completedAt,
                  ),
                  onTogglePrivate: (service == TrackerServiceId.anilist ||
                          service == TrackerServiceId.kitsu)
                      ? () => _togglePrivate(service, mapping.isPrivate)
                      : null,
                  onStepProgress: (delta) {
                    final next = (mapping.progress + delta).clamp(0, 99999);
                    if (next == mapping.progress) return;
                    _queueProgressUpdate(service, next);
                  },
                  onEditChapterTap: () =>
                      unawaited(_openChapterInputModal(service, mapping)),
                  onUnlink: () => unawaited(_confirmUnlink(service)),
                );
              }(),
            ],
            if (pendingServices.isNotEmpty) ...[
              if (linkedServices.isNotEmpty) const SizedBox(height: 12),
              for (var i = 0; i < pendingServices.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _AutoTrackingPendingCard(
                  service: pendingServices[i],
                  queuedOffline: tracker.isAutoTrackQueuedOffline(
                    widget.bookmarkKey,
                    pendingServices[i],
                  ),
                  onSearchManually: () => _openSearch(pendingServices[i]),
                ),
              ],
            ],
            if (availableServices.isNotEmpty) ...[
              SizedBox(
                height: (linkedServices.isEmpty && pendingServices.isEmpty)
                    ? 4
                    : 18,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  (linkedServices.isEmpty && pendingServices.isEmpty)
                      ? 'Connect a tracker'
                      : 'Add another tracker',
                  style: context.komaText.label.copyWith(
                    color: koma.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: koma.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: context.komaHairline(
                      Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < availableServices.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          indent: 62,
                          color: context.komaHairline(
                            Colors.white.withValues(alpha: 0.06),
                          ),
                        ),
                      () {
                        final service = availableServices[i];
                        final needsReconnect =
                            tracker.accountFor(service)?.connectionState ==
                                TrackerConnectionState.reconnectNeeded;
                        return _UnlinkedRow(
                          service: service,
                          needsReconnect: needsReconnect,
                          onAdd: () => _openSearch(service),
                          onReconnect: _openIntegrations,
                        );
                      }(),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ChapterInputDialog extends StatefulWidget {
  const _ChapterInputDialog({
    required this.service,
    required this.initialProgress,
    this.totalChapters,
  });

  final TrackerServiceId service;
  final int initialProgress;
  final int? totalChapters;

  @override
  State<_ChapterInputDialog> createState() => _ChapterInputDialogState();
}

class _ChapterInputDialogState extends State<_ChapterInputDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: '${widget.initialProgress}');
    _ctrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _ctrl.text.length,
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final value = int.tryParse(_ctrl.text.trim());
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final total = widget.totalChapters;
    final hasTotal = total != null && total > 0;
    return KomaGlassDialog(
      title: 'Set chapter',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            hasTotal
                ? '${widget.service.displayName} • $total chapters'
                : widget.service.displayName,
            style: context.komaText.bodySmall.copyWith(
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            key: Key('tracking_chapter_input_${widget.service.id}'),
            controller: _ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            textAlign: TextAlign.center,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(5),
            ],
            style: context.komaText.title.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            decoration: InputDecoration(
              hintText: '0',
              suffixText: hasTotal ? '/ $total' : null,
              suffixStyle: context.komaText.bodySmall.copyWith(
                color: colors.textMuted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              filled: true,
              fillColor: colors.surface,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.12),
                  ),
                ),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.12),
                  ),
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(
                  color: colors.primary,
                  width: 1.5,
                ),
              ),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          key: Key('tracking_chapter_confirm_${widget.service.id}'),
          onPressed: _submit,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _UnlinkedRow extends StatelessWidget {
  const _UnlinkedRow({
    required this.service,
    this.needsReconnect = false,
    required this.onAdd,
    required this.onReconnect,
  });

  final TrackerServiceId service;
  final bool needsReconnect;
  final VoidCallback onAdd;
  final VoidCallback onReconnect;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          TrackerLogo(service: service, size: 36, borderRadius: 10),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  service.displayName,
                  style: context.komaText.bodyStrong.copyWith(
                    color: koma.textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  needsReconnect ? 'Session expired' : 'Not linked',
                  style: context.komaText.meta.copyWith(
                    color: needsReconnect ? AppColors.warning : koma.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: needsReconnect
                ? AppColors.warning.withValues(alpha: 0.14)
                : koma.surfaceHigh,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key(
                needsReconnect
                    ? 'tracking_reconnect_${service.id}'
                    : 'tracking_add_${service.id}',
              ),
              onTap: needsReconnect ? onReconnect : onAdd,
              child: Container(
                constraints: const BoxConstraints(minWidth: 72, minHeight: 38),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                child: Text(
                  needsReconnect ? 'Reconnect' : 'Add',
                  style: context.komaText.label.copyWith(
                    fontWeight: FontWeight.w700,
                    color: needsReconnect
                        ? AppColors.warning
                        : koma.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AutoTrackingPendingCard extends StatelessWidget {
  const _AutoTrackingPendingCard({
    required this.service,
    this.queuedOffline = false,
    required this.onSearchManually,
  });

  final TrackerServiceId service;
  final bool queuedOffline;
  final VoidCallback onSearchManually;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      key: Key('tracking_pending_${service.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: koma.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: context.komaHairline(
            isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.08),
          ),
        ),
      ),
      child: Row(
        children: [
          TrackerLogo(service: service, size: 36, borderRadius: 10),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  service.displayName,
                  style: context.komaText.bodyStrong.copyWith(
                    color: koma.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    if (queuedOffline)
                      Icon(
                        Icons.schedule_rounded,
                        size: 13,
                        color: koma.textMuted,
                      )
                    else
                      SizedBox(
                        width: 11,
                        height: 11,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: koma.textMuted,
                        ),
                      ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        queuedOffline
                            ? 'Queued · will sync when online'
                            : 'Auto-tracking · syncing in background',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.meta.copyWith(
                          color: koma.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: koma.surfaceHigh,
            borderRadius: BorderRadius.circular(12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('tracking_pending_pick_${service.id}'),
              onTap: onSearchManually,
              child: Container(
                constraints: const BoxConstraints(minWidth: 58, minHeight: 36),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                child: Text(
                  'Pick',
                  style: context.komaText.label.copyWith(
                    fontWeight: FontWeight.w700,
                    color: koma.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkedTrackerCard extends StatelessWidget {
  const _LinkedTrackerCard({
    required this.service,
    required this.mapping,
    required this.sheetTitle,
    required this.scoreFormat,
    required this.isConnected,
    this.needsReconnect = false,
    this.syncPending = false,
    required this.onReconnect,
    required this.onStatusTap,
    required this.onScoreTap,
    required this.onStartDateTap,
    required this.onFinishDateTap,
    this.onTogglePrivate,
    required this.onStepProgress,
    required this.onEditChapterTap,
    required this.onUnlink,
  });

  final TrackerServiceId service;
  final TrackerMangaMapping mapping;
  final String sheetTitle;
  final String scoreFormat;
  final bool isConnected;
  final bool needsReconnect;
  final bool syncPending;
  final VoidCallback onReconnect;
  final VoidCallback onStatusTap;
  final VoidCallback onScoreTap;
  final VoidCallback onStartDateTap;
  final VoidCallback onFinishDateTap;
  final VoidCallback? onTogglePrivate;
  final ValueChanged<int> onStepProgress;
  final VoidCallback onEditChapterTap;
  final VoidCallback onUnlink;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBorder = context.komaHairline(
      isDark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.08),
    );
    final controlBorder = context.komaHairline(
      isDark
          ? Colors.white.withValues(alpha: 0.10)
          : Colors.black.withValues(alpha: 0.08),
    );
    final hasScore = mapping.score100 > 0;
    final scoreLabel = hasScore
        ? formatTrackerScore(mapping.score100, scoreFormat)
        : 'Rate';
    final total = mapping.mediaChapters;
    final hasTotal = total != null && total > 0;
    final ratio = hasTotal ? (mapping.progress / total).clamp(0.0, 1.0) : 0.0;
    final progressLabel = hasTotal
        ? '${mapping.progress} / $total'
        : 'Ch. ${mapping.progress}';
    // Avoid repeating the exact same long manga title directly beneath the
    // sheet subtitle; only show the remote title when it differs.
    final remoteTitle = mapping.titleSnapshot.trim();
    final showRemoteTitle = remoteTitle.isNotEmpty &&
        remoteTitle.toLowerCase() != sheetTitle.trim().toLowerCase();

    return Container(
      key: Key('tracking_linked_${service.id}'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: koma.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cardBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: official logo + name (+ differing remote title) + unlink action
          Row(
            children: [
              TrackerLogo(service: service, size: 38, borderRadius: 10),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            service.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.komaText.bodyStrong.copyWith(
                              color: koma.textPrimary,
                            ),
                          ),
                        ),
                        if (syncPending) ...[
                          const SizedBox(width: 6),
                          Text(
                            '· Syncing…',
                            style: context.komaText.meta.copyWith(
                              color: koma.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (showRemoteTitle) ...[
                      const SizedBox(height: 1),
                      Text(
                        remoteTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.meta.copyWith(
                          color: koma.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Material(
                color: AppColors.danger.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: Key('tracking_unlink_${service.id}'),
                  onTap: onUnlink,
                  child: const Tooltip(
                    message: 'Unlink tracker',
                    child: SizedBox(
                      width: 36,
                      height: 36,
                      child: Icon(
                        Icons.link_off_rounded,
                        size: 18,
                        color: AppColors.danger,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),

          if (hasTotal) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 3.5,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: koma.surfaceHigh),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: ratio,
                      child: ColoredBox(color: koma.primary),
                    ),
                  ],
                ),
              ),
            ),
          ],

          if (needsReconnect) ...[
            const SizedBox(height: 10),
            Material(
              color: AppColors.warning.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: Key('tracking_reconnect_${service.id}'),
                onTap: onReconnect,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        size: 16,
                        color: AppColors.warning,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Session expired',
                          style: context.komaText.meta.copyWith(
                            color: AppColors.warning,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Text(
                        'Reconnect',
                        style: context.komaText.meta.copyWith(
                          color: AppColors.warning,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Primary row: aligned 50/50 split matching metadata grid below
          Row(
            children: [
              Expanded(
                child: Material(
                  color: koma.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: Key('tracking_status_${service.id}'),
                    onTap: isConnected ? onStatusTap : null,
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: koma.primary.withValues(alpha: 0.28),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _statusIcon(mapping.status),
                            size: 16,
                            color: isConnected ? koma.primary : koma.textMuted,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              trackerStatusLabel(mapping.status),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.komaText.label.copyWith(
                                fontWeight: FontWeight.w700,
                                color: isConnected
                                    ? koma.textPrimary
                                    : koma.textMuted,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: koma.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: koma.surfaceHigh,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: controlBorder),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        key: Key('tracking_dec_${service.id}'),
                        tooltip: 'Previous chapter',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 44,
                        ),
                        onPressed: (isConnected && mapping.progress > 0)
                            ? () => onStepProgress(-1)
                            : null,
                        icon: const Icon(Icons.remove_rounded, size: 17),
                      ),
                      Expanded(
                        child: Tooltip(
                          message: 'Tap to enter chapter number',
                          child: InkWell(
                            key: Key('tracking_chapter_edit_${service.id}'),
                            borderRadius: BorderRadius.circular(8),
                            onTap: isConnected ? onEditChapterTap : null,
                            child: Center(
                              child: Text(
                                progressLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.komaText.label.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: koma.textPrimary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        key: Key('tracking_inc_${service.id}'),
                        tooltip: 'Next chapter',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 44,
                        ),
                        onPressed: isConnected ? () => onStepProgress(1) : null,
                        icon: const Icon(Icons.add_rounded, size: 17),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 8),

          // Balanced 2-row metadata grid (flush left & right, zero ragged wraps)
          Row(
            children: [
              Expanded(
                child: _MetaTile(
                  key: Key('tracking_score_${service.id}'),
                  icon: hasScore
                      ? Icons.star_rounded
                      : Icons.star_border_rounded,
                  label: scoreLabel,
                  active: hasScore,
                  tabular: hasScore,
                  onTap: isConnected ? onScoreTap : null,
                ),
              ),
              if (onTogglePrivate != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: _MetaTile(
                    key: Key('tracking_private_${service.id}'),
                    icon: mapping.isPrivate
                        ? Icons.lock_outline_rounded
                        : Icons.public_rounded,
                    label: mapping.isPrivate ? 'Private' : 'Public',
                    active: mapping.isPrivate,
                    onTap: isConnected ? onTogglePrivate : null,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _MetaTile(
                  key: Key('tracking_start_${service.id}'),
                  icon: Icons.calendar_today_outlined,
                  label: mapping.startedAt != null
                      ? _formatShortDate(mapping.startedAt!)
                      : 'Start date',
                  active: mapping.startedAt != null,
                  onTap: isConnected ? onStartDateTap : null,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetaTile(
                  key: Key('tracking_finish_${service.id}'),
                  icon: Icons.event_available_outlined,
                  label: mapping.completedAt != null
                      ? _formatShortDate(mapping.completedAt!)
                      : 'Finish date',
                  active: mapping.completedAt != null,
                  onTap: isConnected ? onFinishDateTap : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetaTile extends StatelessWidget {
  const _MetaTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.tabular = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final enabled = onTap != null;
    final fg = !enabled
        ? koma.textMuted.withValues(alpha: 0.55)
        : (active ? koma.textPrimary : koma.textMuted);

    return Material(
      color: koma.surfaceHigh.withValues(alpha: active ? 1.0 : 0.72),
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: context.komaHairline(
                isDark
                    ? Colors.white.withValues(alpha: active ? 0.12 : 0.08)
                    : Colors.black.withValues(alpha: active ? 0.10 : 0.06),
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: active ? koma.primary : fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.komaText.meta.copyWith(
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    color: fg,
                    fontFeatures:
                        tabular ? const [FontFeature.tabularFigures()] : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Picks the clearest secondary title (preferring English/Latin over raw CJK)
/// so Romaji hits from MAL display their English counterpart underneath.
String? _pickSearchAltTitle(TrackerSearchResult hit) {
  final primaryLower = hit.title.trim().toLowerCase();
  final latinRe = RegExp(r'[A-Za-z]{2,}');
  String? fallback;
  for (final raw in hit.altTitles) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == primaryLower) continue;
    if (latinRe.hasMatch(trimmed)) return trimmed;
    fallback ??= trimmed;
  }
  return fallback;
}

class _SearchBindView extends StatelessWidget {
  const _SearchBindView({
    required this.service,
    required this.controller,
    required this.searching,
    required this.binding,
    required this.error,
    required this.results,
    required this.onBack,
    required this.onSearch,
    required this.onSelect,
  });

  final TrackerServiceId service;
  final TextEditingController controller;
  final bool searching;
  final bool binding;
  final String? error;
  final List<TrackerSearchResult> results;
  final VoidCallback onBack;
  final VoidCallback onSearch;
  final ValueChanged<TrackerSearchResult> onSelect;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.78,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Back',
                  onPressed: onBack,
                  icon: Icon(
                    Icons.arrow_back_rounded,
                    color: koma.textPrimary,
                  ),
                ),
                TrackerLogo(service: service, size: 24, borderRadius: 6),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Link ${service.displayName}',
                    style: context.komaText.bodyStrong.copyWith(
                      color: koma.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              height: 44,
              decoration: BoxDecoration(
                // Distinct surface against KomaGlassSheet's surfaceHigh fill.
                color: koma.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: context.komaHairline(
                    Theme.of(context).brightness == Brightness.dark
                        ? Colors.white.withValues(alpha: 0.10)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                ),
              ),
              child: TextField(
                key: Key('tracking_search_input_${service.id}'),
                controller: controller,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => onSearch(),
                style: context.komaText.bodySmall.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: koma.textPrimary,
                ),
                decoration: InputDecoration(
                  filled: false,
                  isDense: true,
                  hintText: 'Search ${service.displayName}...',
                  hintStyle: context.komaText.bodySmall.copyWith(
                    fontSize: 14,
                    color: koma.textMuted.withValues(alpha: 0.8),
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 19,
                    color: koma.textMuted,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 44,
                  ),
                  suffixIcon: IconButton(
                    tooltip: 'Search',
                    onPressed: searching ? null : onSearch,
                    icon: Icon(
                      Icons.arrow_forward_rounded,
                      size: 19,
                      color: searching ? koma.textMuted : koma.primary,
                    ),
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (searching || binding)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: KomaCircularProgressIndicator(
                  size: 28,
                  strokeWidth: 2.5,
                  color: koma.primary,
                ),
              )
            else if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  error!,
                  textAlign: TextAlign.center,
                  style: context.komaText.bodySmall.copyWith(
                    color: AppColors.danger,
                  ),
                ),
              )
            else if (results.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No matches found.',
                  style: context.komaText.bodySmall.copyWith(
                    color: koma.textMuted,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: results.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, index) {
                    final hit = results[index];
                    final altSubtitle = _pickSearchAltTitle(hit);
                    final details = [
                      if (hit.mediaType != null && hit.mediaType!.isNotEmpty)
                        hit.mediaType!.toUpperCase(),
                      if (hit.totalChapters != null && hit.totalChapters! > 0)
                        '${hit.totalChapters} ch',
                    ].join(' · ');
                    return Material(
                      color: koma.surface,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: Key('tracking_result_${service.id}_${hit.remoteId}'),
                        onTap: () => onSelect(hit),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 44,
                                height: 62,
                                child: CoverImage(
                                  url: hit.coverUrl,
                                  borderRadius: 9,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      hit.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.komaText.bodySmallStrong
                                          .copyWith(color: koma.textPrimary),
                                    ),
                                    if (altSubtitle != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        altSubtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: context.komaText.meta.copyWith(
                                          color: koma.textMuted,
                                        ),
                                      ),
                                    ],
                                    if (details.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        details,
                                        style: context.komaText.meta.copyWith(
                                          color: koma.textMuted,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                Icons.add_circle_outline_rounded,
                                size: 20,
                                color: koma.textMuted,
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
    );
  }
}
