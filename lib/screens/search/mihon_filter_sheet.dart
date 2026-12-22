import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../services/mihon/mihon_extension_model.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_morphing_loader.dart';
import '../../widgets/pressable.dart';
import '../../widgets/source_logo.dart';
import 'mihon_filter_list.dart';

/// What the reader committed in [MihonFilterSheet].
///
/// [activeCount] is the number of filters that differ from the source's own
/// pristine defaults. Native `getFilterList()` always serializes a full list,
/// so it is the only honest "is the reader filtering?" signal.
class MihonFilterResult {
  const MihonFilterResult({
    required this.applied,
    required this.defaults,
    required this.activeCount,
  });

  final List<Map<String, dynamic>> applied;
  final List<Map<String, dynamic>> defaults;
  final int activeCount;

  bool get isActive => activeCount > 0;
}

/// Opens the filter sheet for one community extension source.
///
/// The sheet opens IMMEDIATELY and loads the source's filters inside it, so the
/// filter button never looks dead while the native host dex-loads the
/// extension. A failure or timeout becomes an in-sheet Retry instead of an
/// unhandled future that leaves the button doing nothing.
Future<MihonFilterResult?> showMihonFilterSheet({
  required BuildContext context,
  required String sourceName,
  required String sourceId,
  String lang = 'en',
  List<Map<String, dynamic>> applied = const [],
  MihonExtensionService? service,
}) {
  return showKomaSheetModal<MihonFilterResult>(
    context: context,
    builder: (_) => MihonFilterSheet(
      sourceName: sourceName,
      sourceId: sourceId,
      lang: lang,
      applied: applied,
      service: service,
    ),
  );
}

enum _SheetStatus { loading, ready, error }

/// Dynamic filter bottom sheet for Mihon extension sources.
class MihonFilterSheet extends StatefulWidget {
  const MihonFilterSheet({
    super.key,
    required this.sourceName,
    this.sourceId,
    this.lang = 'en',
    this.filters,
    this.applied = const [],
    this.service,
    this.onApply,
    this.fetchTimeout = const Duration(seconds: 8),
  });

  final String sourceName;

  /// Extension language, shown in the source card exactly as the Search tab
  /// does ("EN extension filters").
  final String lang;

  /// Required when [filters] is null: the sheet loads the filter list itself.
  final String? sourceId;

  /// Pristine filter list. When supplied the sheet skips loading entirely,
  /// which is what tests and already-fetched screens do.
  final List<MihonFilter>? filters;

  /// Previously committed values, layered over [filters] so reopening the
  /// sheet shows what the reader actually set instead of snapping back.
  final List<Map<String, dynamic>> applied;

  final MihonExtensionService? service;

  /// Called with the committed result just before the sheet pops. The modal
  /// also returns it from [showMihonFilterSheet].
  final ValueChanged<MihonFilterResult>? onApply;

  final Duration fetchTimeout;

  @override
  State<MihonFilterSheet> createState() => _MihonFilterSheetState();
}

class _MihonFilterSheetState extends State<MihonFilterSheet> {
  _SheetStatus _status = _SheetStatus.loading;
  List<MihonFilter> _defaults = const [];
  List<MihonFilter> _working = const [];
  String? _error;

  /// Bumped on every wholesale replacement of [_working] so [MihonFilterList]
  /// is rebuilt from a clean State (stale text controllers/controllers gone).
  int _generation = 0;

  /// Identifies the in-flight load so a Retry supersedes the previous attempt.
  Object? _loadToken;

  /// Tracks the header badge without rebuilding the whole sheet on every chip.
  final ValueNotifier<int> _activeCount = ValueNotifier(0);

  VoidCallback? _cancelTransitionHook;
  bool _initialLoadScheduled = false;

  @override
  void initState() {
    super.initState();
    final supplied = widget.filters;
    if (supplied != null) {
      _adopt(supplied);
    } else if (widget.sourceId != null && widget.sourceId!.isNotEmpty) {
      final service = widget.service ?? MihonExtensionService.instance;
      final cached = service.cachedFilters(widget.sourceId!);
      if (cached != null) {
        _adopt(cached);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_status == _SheetStatus.loading && !_initialLoadScheduled) {
      _initialLoadScheduled = true;
      _cancelTransitionHook = whenSheetTransitionSettled(context, () {
        if (!mounted) return;
        unawaited(_load());
      });
    }
  }

  @override
  void dispose() {
    _cancelTransitionHook?.call();
    _activeCount.dispose();
    super.dispose();
  }

  void _adopt(List<MihonFilter> defaults) {
    _defaults = MihonFilter.cloneAll(defaults);
    _working = MihonFilter.withApplied(defaults: defaults, applied: widget.applied);
    _status = _SheetStatus.ready;
    _error = null;
    _generation++;
    _refreshActiveCount();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final token = Object();
    _loadToken = token;
    setState(() {
      _status = _SheetStatus.loading;
      _error = null;
    });

    final sourceId = widget.sourceId;
    if (sourceId == null || sourceId.isEmpty) {
      setState(() {
        _status = _SheetStatus.error;
        _error = 'This extension exposes no filters.';
      });
      return;
    }

    try {
      final service = widget.service ?? MihonExtensionService.instance;
      final fetch = await service
          .getFilters(sourceId, forceRefresh: forceRefresh)
          .timeout(widget.fetchTimeout);
      if (!mounted || !identical(_loadToken, token)) return;
      if (fetch.filters.isEmpty && fetch.hasError) {
        setState(() {
          _status = _SheetStatus.error;
          _error = 'Could not load filters for ${widget.sourceName}: ${fetch.error}';
        });
        return;
      }
      setState(() => _adopt(fetch.filters));
    } catch (e) {
      if (!mounted || !identical(_loadToken, token)) return;
      setState(() {
        _status = _SheetStatus.error;
        _error = 'Could not load filters for ${widget.sourceName}: '
            '${MihonExtensionService.describeFailure(e)}';
      });
    }
  }

  List<Map<String, dynamic>> _serialize(List<MihonFilter> filters) =>
      [for (final filter in filters) filter.toJson()];

  void _refreshActiveCount() {
    final applied = _serialize(_working);
    _activeCount.value = mihonActiveFilterCount(applied, defaults: _serialize(_defaults));
  }

  /// Local reset: wipes the working copy only. The sheet still has to be
  /// applied for the parent to hear about it, so Clear all followed by Cancel
  /// changes nothing (and inversion: Reset-then-Cancel can never destroy a
  /// filter the reader already had).
  void _clearAll() {
    HapticFeedback.lightImpact();
    setState(() {
      _working = MihonFilter.cloneAll(_defaults);
      _generation++;
    });
    _refreshActiveCount();
  }

  void _apply() {
    HapticFeedback.mediumImpact();
    final applied = _serialize(_working);
    final defaults = _serialize(_defaults);
    final result = MihonFilterResult(
      applied: applied,
      defaults: defaults,
      activeCount: mihonActiveFilterCount(applied, defaults: defaults),
    );
    widget.onApply?.call(result);
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final media = MediaQuery.of(context);
    final maxHeight = media.size.height * 0.86;

    return KomaGlassSheet(
      title: 'Filters',
      subtitle: 'Filter the browse feeds',
      trailingAction: ValueListenableBuilder<int>(
        valueListenable: _activeCount,
        builder: (context, count, _) {
          if (count == 0) return const SizedBox.shrink();
          return TextButton(
            onPressed: _clearAll,
            style: TextButton.styleFrom(
              foregroundColor: colors.textMuted,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 44),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'Clear all',
              style: context.komaText.label.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          );
        },
      ),
      maxHeight: maxHeight,
      avoidKeyboard: true,
      footer: _actions(colors),
      child: _body(colors),
    );
  }

  /// One source card, the same shape the Search tab's unified sheet renders
  /// for a community extension, with the filter controls inside it.
  Widget _body(KomaColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: context.komaHairline(Colors.white.withValues(alpha: 0.06)),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colors.surfaceHigh,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: context.komaHairline(
                        Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: SourceLogo(
                      sourceId: 'mihon_${widget.sourceId}',
                      size: 36,
                      borderRadius: 9,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.sourceName,
                        style: context.komaText.bodySmallStrong.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${widget.lang.toUpperCase()} extension filters',
                        style: context.komaText.meta,
                      ),
                    ],
                  ),
                ),
                // The count is the honest "is the reader filtering?" signal:
                // the native payload is always full (see [mihonActiveFilterCount]).
                ValueListenableBuilder<int>(
                  valueListenable: _activeCount,
                  builder: (context, count, _) {
                    if (count <= 0) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text(
                        '$count active',
                        style: context.komaText.meta.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.primary,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(height: 1, color: colors.textMuted.withValues(alpha: 0.08)),
            const SizedBox(height: 14),
            _filtersArea(colors),
          ],
        ),
      ),
    );
  }

  /// The filter list is the card's flexible body: a long vocabulary scrolls
  /// inside the card while the header (source name + live count) stays put.
  /// Every other state is content-sized, so a short sheet stays short.
  Widget _filtersArea(KomaColors colors) {
    if (_status == _SheetStatus.ready && _working.isNotEmpty) {
      return Flexible(
        child: MihonFilterList(
          key: ValueKey('mihon-filter-list-$_generation'),
          filters: _working,
          onChanged: _refreshActiveCount,
          padding: EdgeInsets.zero,
          scrollable: true,
        ),
      );
    }
    return _cardBody(colors);
  }

  Widget _cardBody(KomaColors colors) {
    switch (_status) {
      case _SheetStatus.loading:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              KomaMorphingLoader(
                size: 28,
                contained: true,
                color: colors.primary,
              ),
              const SizedBox(height: 14),
              Text(
                'Loading filters...',
                style: context.komaText.bodySmall,
              ),
            ],
          ),
        );
      case _SheetStatus.error:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.tune_rounded, size: 26, color: colors.textMuted),
              const SizedBox(height: 12),
              Text(
                _error ?? 'Filters are unavailable.',
                textAlign: TextAlign.center,
                style: context.komaText.bodySmall.copyWith(height: 1.35),
              ),
              const SizedBox(height: 16),
              PressableScale(
                onTap: () => unawaited(_load(forceRefresh: true)),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.primary.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    'Retry',
                    style: context.komaText.label.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.primary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      case _SheetStatus.ready:
        // Only reachable for an empty list; the list itself is rendered by
        // [_filtersArea] so it can own the card's flexible body.
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'This source exposes no filters.',
                textAlign: TextAlign.center,
                style: context.komaText.bodySmall,
              ),
              if (widget.sourceId != null && widget.sourceId!.isNotEmpty) ...[
                const SizedBox(height: 12),
                PressableScale(
                  onTap: () => unawaited(_load(forceRefresh: true)),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: colors.primary.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      'Retry',
                      style: context.komaText.label.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
    }
  }

  Widget _actions(KomaColors colors) {
    final ready = _status == _SheetStatus.ready;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
      child: Row(
        children: [
          Expanded(
            child: PressableScale(
              onTap: () => Navigator.of(context).pop(),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: context.komaHairline(
                      Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                ),
                child: Center(
                  child: Text(
                    'Cancel',
                    style: context.komaText.bodyStrong.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: PressableScale(
              // _apply reports the heavier impact itself; a press tick on top
              // of it reads as a double buzz.
              haptics: false,
              onTap: ready ? _apply : null,
              child: Opacity(
                opacity: ready ? 1 : 0.5,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: colors.onPrimary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Apply',
                        style: context.komaText.button.copyWith(
                          color: colors.onPrimary,
                        ),
                      ),
                    ],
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
