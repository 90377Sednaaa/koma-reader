/// Per-manga multi-tracker sheet letting readers link, update, and unlink
/// AniList, MyAnimeList, Kitsu, and MangaUpdates simultaneously for one title.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/tracker_provider.dart';
import '../screens/integrations/integrations_screen.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import '../tracker/tracker_models.dart';
import '../tracker/tracker_service_id.dart';
import '../tracker/tracker_status.dart';
import 'cover_image.dart';
import 'glass/glass.dart';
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

  @override
  void dispose() {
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
      final hits = await tracker.searchTrackerManga(service, query);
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
      builder: (ctx) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final status in TrackerStatus.values)
              ListTile(
                title: Text(trackerStatusLabel(status)),
                trailing: status == current
                    ? Icon(
                        Icons.check_rounded,
                        color: ctx.komaColors.primary,
                      )
                    : null,
                onTap: () => Navigator.of(ctx).pop(status),
              ),
          ],
        ),
      ),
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

  Future<void> _pickScore(TrackerServiceId service, int currentScore100) async {
    final initial = (currentScore100 / 10).round().clamp(0, 10);
    final picked = await showKomaGlassSheet<int>(
      context: context,
      title: '${service.displayName} score',
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var s = 0; s <= 10; s++)
              ChoiceChip(
                label: Text(s == 0 ? 'Unrated' : '$s/10'),
                selected: s == initial,
                onSelected: (_) => Navigator.of(ctx).pop(s * 10),
              ),
          ],
        ),
      ),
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

  Future<void> _stepProgress(TrackerServiceId service, int next) async {
    final tracker = context.read<TrackerProvider>();
    final ok = await tracker.updateTrackerEntry(
      service: service,
      bookmarkKey: widget.bookmarkKey,
      progress: next,
    );
    if (!ok && mounted) {
      showKomaToast(
        context,
        message: tracker.lastError ?? 'Could not update ${service.displayName}.',
        icon: Icons.error_outline_rounded,
      );
    }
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
    final dividerColor = context.komaHairline(
      Colors.white.withValues(alpha: 0.08),
    );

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
    final servicesToShow = <TrackerServiceId>[
      for (final s in TrackerServiceId.values)
        if (connected.contains(s) ||
            tracker.accountFor(s)?.connectionState ==
                TrackerConnectionState.reconnectNeeded ||
            linked.any((m) => TrackerServiceId.tryParse(m.tracker) == s))
          s,
    ];

    if (servicesToShow.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.sync_rounded, size: 32, color: koma.textMuted),
            const SizedBox(height: 10),
            Text(
              'Connect AniList, MyAnimeList, Kitsu, or MangaUpdates to sync this title across one or more trackers.',
              textAlign: TextAlign.center,
              style: context.komaText.bodySmall.copyWith(
                color: koma.textMuted,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const IntegrationsScreen(),
                  ),
                );
              },
              child: const Text('Open Integrations'),
            ),
          ],
        ),
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.72,
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        itemCount: servicesToShow.length,
        separatorBuilder: (_, _) => Divider(height: 1, color: dividerColor),
        itemBuilder: (ctx, index) {
          final service = servicesToShow[index];
          final needsReconnect = tracker.accountFor(service)?.connectionState ==
              TrackerConnectionState.reconnectNeeded;
          final mapping =
              tracker.mappingForTracker(widget.bookmarkKey, service);
          if (mapping == null) {
            return _UnlinkedRow(
              service: service,
              needsReconnect: needsReconnect,
              onAdd: () => _openSearch(service),
              onReconnect: _openIntegrations,
            );
          }
          return _LinkedRow(
            service: service,
            mapping: mapping,
            isConnected: tracker.isConnectedTo(service),
            needsReconnect: needsReconnect,
            onReconnect: _openIntegrations,
            onStatusTap: () => _pickStatus(service, mapping.status),
            onScoreTap: () =>
                _pickScore(service, mapping.score100.round()),
            onStepProgress: (delta) {
              final next = (mapping.progress + delta).clamp(0, 99999);
              if (next == mapping.progress) return;
              unawaited(_stepProgress(service, next));
            },
            onUnlink: () => tracker.unlinkTrackerFromBookmark(
              service: service,
              bookmarkKey: widget.bookmarkKey,
            ),
          );
        },
      ),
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
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          TrackerLogo(service: service, size: 36),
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
                const SizedBox(height: 2),
                Text(
                  needsReconnect ? 'Session expired · Reconnect' : 'Not linked',
                  style: context.komaText.meta.copyWith(
                    color: needsReconnect ? AppColors.warning : koma.textMuted,
                  ),
                ),
              ],
            ),
          ),
          OutlinedButton(
            key: Key(
              needsReconnect
                  ? 'tracking_reconnect_${service.id}'
                  : 'tracking_add_${service.id}',
            ),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(72, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: needsReconnect ? onReconnect : onAdd,
            child: Text(needsReconnect ? 'Reconnect' : 'Add'),
          ),
        ],
      ),
    );
  }
}

class _LinkedRow extends StatelessWidget {
  const _LinkedRow({
    required this.service,
    required this.mapping,
    required this.isConnected,
    this.needsReconnect = false,
    required this.onReconnect,
    required this.onStatusTap,
    required this.onScoreTap,
    required this.onStepProgress,
    required this.onUnlink,
  });

  final TrackerServiceId service;
  final TrackerMangaMapping mapping;
  final bool isConnected;
  final bool needsReconnect;
  final VoidCallback onReconnect;
  final VoidCallback onStatusTap;
  final VoidCallback onScoreTap;
  final ValueChanged<int> onStepProgress;
  final VoidCallback onUnlink;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final score10 = (mapping.score100 / 10).round();
    final total = mapping.mediaChapters;
    final progressLabel = (total != null && total > 0)
        ? '${mapping.progress} / $total'
        : 'Ch. ${mapping.progress}';

    return Padding(
      key: Key('tracking_linked_${service.id}'),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TrackerLogo(service: service, size: 36),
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
                    if (mapping.titleSnapshot.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        mapping.titleSnapshot,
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
              IconButton(
                key: Key('tracking_unlink_${service.id}'),
                tooltip: 'Unlink ${service.displayName}',
                onPressed: onUnlink,
                icon: const Icon(
                  Icons.link_off_rounded,
                  size: 20,
                  color: AppColors.danger,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (needsReconnect) ...[
            InkWell(
              key: Key('tracking_reconnect_${service.id}'),
              borderRadius: BorderRadius.circular(10),
              onTap: onReconnect,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Session expired · Reconnect',
                      style: context.komaText.meta.copyWith(
                        color: AppColors.warning,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _SheetActionPill(
                key: Key('tracking_status_${service.id}'),
                label: trackerStatusLabel(mapping.status),
                onTap: isConnected ? onStatusTap : null,
              ),
              Container(
                decoration: BoxDecoration(
                  color: koma.surfaceHigh,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: Key('tracking_dec_${service.id}'),
                      tooltip: 'Previous chapter',
                      visualDensity: VisualDensity.compact,
                      constraints:
                          const BoxConstraints(minWidth: 40, minHeight: 40),
                      onPressed: (isConnected && mapping.progress > 0)
                          ? () => onStepProgress(-1)
                          : null,
                      icon: const Icon(Icons.remove_rounded, size: 16),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        progressLabel,
                        style: context.komaText.label.copyWith(
                          color: koma.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      key: Key('tracking_inc_${service.id}'),
                      tooltip: 'Next chapter',
                      visualDensity: VisualDensity.compact,
                      constraints:
                          const BoxConstraints(minWidth: 40, minHeight: 40),
                      onPressed: isConnected ? () => onStepProgress(1) : null,
                      icon: const Icon(Icons.add_rounded, size: 16),
                    ),
                  ],
                ),
              ),
              _SheetActionPill(
                key: Key('tracking_score_${service.id}'),
                label: score10 > 0 ? '$score10/10' : 'Rate',
                onTap: isConnected ? onScoreTap : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SheetActionPill extends StatelessWidget {
  const _SheetActionPill({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    return Material(
      color: koma.surfaceHigh,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Text(
            label,
            style: context.komaText.label.copyWith(
              color: onTap == null ? koma.textMuted : koma.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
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
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                TrackerLogo(service: service, size: 22, borderRadius: 6),
                const SizedBox(width: 8),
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
            const SizedBox(height: 8),
            TextField(
              key: Key('tracking_search_input_${service.id}'),
              controller: controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => onSearch(),
              decoration: InputDecoration(
                hintText: 'Search ${service.displayName}',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                suffixIcon: IconButton(
                  tooltip: 'Search',
                  onPressed: searching ? null : onSearch,
                  icon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (searching || binding)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            else if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  error!,
                  textAlign: TextAlign.center,
                  style: context.komaText.bodySmall.copyWith(
                    color: koma.textMuted,
                  ),
                ),
              )
            else if (results.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'No matches found.',
                  style: context.komaText.bodySmall.copyWith(
                    color: koma.textMuted,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: results.length,
                  itemBuilder: (_, index) {
                    final hit = results[index];
                    final details = [
                      if (hit.mediaType != null && hit.mediaType!.isNotEmpty)
                        hit.mediaType!.toUpperCase(),
                      if (hit.totalChapters != null && hit.totalChapters! > 0)
                        '${hit.totalChapters} ch',
                    ].join(' · ');
                    return ListTile(
                      key: Key('tracking_result_${service.id}_${hit.remoteId}'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      leading: SizedBox(
                        width: 40,
                        height: 56,
                        child: CoverImage(url: hit.coverUrl, borderRadius: 8),
                      ),
                      title: Text(
                        hit.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.bodySmallStrong,
                      ),
                      subtitle: details.isNotEmpty
                          ? Text(
                              details,
                              style: context.komaText.meta.copyWith(
                                color: koma.textMuted,
                              ),
                            )
                          : null,
                      onTap: () => onSelect(hit),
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
