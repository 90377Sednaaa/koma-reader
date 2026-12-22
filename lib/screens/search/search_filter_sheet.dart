part of 'search_screen.dart';

/// Specific-source filter bottom sheet.
///
/// Filtering is strictly per-extension (never across "All Sources"). If the
/// user opens Filters while on `All Sources` (or Local), the sheet first lets
/// them pick a specific extension, then renders that extension's filters
/// directly on the sheet canvas with zero nested card containers.
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({
    required this.scope,
    required this.mihonSources,
    required this.mihonFilters,
    required this.mihonCounts,
    required this.onApply,
    this.onSaveSearch,
  });

  final String scope;
  final List<MihonSourceAdapter> mihonSources;
  final Map<String, List<Map<String, dynamic>>> mihonFilters;
  final ValueListenable<Map<String, int>> mihonCounts;
  final void Function(
    String scope,
    Map<String, List<Map<String, dynamic>>> mihonFilters,
    Map<String, int> mihonActiveCounts,
  ) onApply;
  final void Function(
    String sourceId,
    List<Map<String, dynamic>> filters,
  )? onSaveSearch;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  late final Map<String, List<Map<String, dynamic>>> _mihonDraft = {
    for (final entry in widget.mihonFilters.entries)
      entry.key: List<Map<String, dynamic>>.from(entry.value),
  };
  final Map<String, List<MihonFilter>> _mihonLoadedFilters = {};
  final Map<String, List<Map<String, dynamic>>> _mihonRawDefaults = {};
  final Map<String, int> _mihonFilterVersions = {};
  final Set<String> _mihonLoading = {};
  final Map<String, String> _mihonErrors = {};
  final Map<String, int> _mihonActiveCounts = {};
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);

  VoidCallback? _cancelTransitionHook;
  bool _initialLoadScheduled = false;

  /// Currently selected extension id, or null when the user must pick a
  /// specific source first (e.g. opened from `All Sources`).
  String? _selectedSourceId;
  bool _pickingSource = false;

  MihonSourceAdapter? get _activeSource {
    final id = _selectedSourceId;
    if (id == null) return null;
    for (final s in widget.mihonSources) {
      if (s.id == id) return s;
    }
    return null;
  }

  int get _activeSourceFilterCount {
    final id = _selectedSourceId;
    if (id == null) return 0;
    return _mihonActiveCounts[id] ?? 0;
  }

  @override
  void initState() {
    super.initState();
    _mihonActiveCounts.addAll(widget.mihonCounts.value);
    if (widget.scope.startsWith('mihon_') &&
        widget.mihonSources.any((s) => s.id == widget.scope)) {
      _selectedSourceId = widget.scope;
      _pickingSource = false;
      final source = _activeSource;
      if (source != null) {
        _hydrateCachedFilters(source);
      }
    } else {
      _selectedSourceId = null;
      _pickingSource = true;
    }
  }

  /// Synchronously populates [_mihonLoadedFilters] when [source]'s filters are
  /// already warm in Dart memory, avoiding any loading flash or transition wait
  /// when reopening the filter sheet.
  bool _hydrateCachedFilters(MihonSourceAdapter source) {
    if (_mihonLoadedFilters.containsKey(source.id)) return true;
    final cached = source.service.cachedFilters(source.sourceId);
    if (cached == null || cached.isEmpty) return false;
    final rawJson = cached.map((f) => f.toJson()).toList();
    var filters = cached;
    final draft = _mihonDraft[source.id];
    if (draft != null && draft.isNotEmpty) {
      filters = MihonFilter.withApplied(defaults: filters, applied: draft);
    }
    final currentJson = [for (final f in filters) f.toJson()];
    _mihonRawDefaults[source.id] = rawJson;
    _mihonLoadedFilters[source.id] = filters;
    _mihonActiveCounts[source.id] =
        mihonActiveFilterCount(currentJson, defaults: rawJson);
    return true;
  }

  @override
  void dispose() {
    _cancelTransitionHook?.call();
    _revision.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialLoadScheduled) return;
    _initialLoadScheduled = true;
    _cancelTransitionHook = whenSheetTransitionSettled(context, () {
      if (!mounted) return;
      final source = _activeSource;
      if (source != null) {
        _queueMihonFilters(source);
      }
    });
  }

  void _selectSource(MihonSourceAdapter source) {
    final hydrated = _hydrateCachedFilters(source);
    setState(() {
      _selectedSourceId = source.id;
      _pickingSource = false;
    });
    if (!hydrated) {
      _queueMihonFilters(source);
    }
  }

  Future<void> _mihonFilterChain = Future<void>.value();

  void _queueMihonFilters(MihonSourceAdapter source, {bool force = false}) {
    _mihonFilterChain = _mihonFilterChain
        .then((_) => _loadMihonFilters(source, force: force))
        .catchError((Object e) {
      if (mounted) {
        setState(() {
          _mihonErrors[source.id] = MihonExtensionService.describeFailure(e);
        });
      }
    });
  }

  Future<void> _loadMihonFilters(
    MihonSourceAdapter source, {
    bool force = false,
  }) async {
    if (_mihonLoadedFilters.containsKey(source.id) && !force) return;
    if (_mihonLoading.contains(source.id)) return;
    if (mounted) {
      setState(() {
        _mihonLoading.add(source.id);
        _mihonErrors.remove(source.id);
      });
    } else {
      _mihonLoading.add(source.id);
      _mihonErrors.remove(source.id);
    }
    try {
      final fetch = await source.service.getFilters(
        source.sourceId,
        forceRefresh: force,
      );
      if (fetch.filters.isEmpty && fetch.hasError) {
        if (!mounted) return;
        setState(() {
          _mihonLoading.remove(source.id);
          _mihonErrors[source.id] = fetch.error!;
        });
        return;
      }
      final raw = fetch.filters;
      final rawJson = raw.map((f) => f.toJson()).toList();
      var filters = raw;
      final draft = _mihonDraft[source.id];
      if (draft != null && draft.isNotEmpty) {
        filters = MihonFilter.withApplied(defaults: filters, applied: draft);
      }
      final currentJson = [for (final f in filters) f.toJson()];
      final count = mihonActiveFilterCount(currentJson, defaults: rawJson);
      if (!mounted) return;
      setState(() {
        _mihonLoading.remove(source.id);
        _mihonRawDefaults[source.id] = rawJson;
        _mihonLoadedFilters[source.id] = filters;
        _mihonActiveCounts[source.id] = count;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _mihonLoading.remove(source.id);
        _mihonErrors[source.id] = MihonExtensionService.describeFailure(e);
      });
    }
  }

  void _clearActiveSource() {
    final source = _activeSource;
    if (source == null) return;
    setState(() {
      _mihonDraft.remove(source.id);
      _mihonActiveCounts.remove(source.id);
      final rawDefaults = _mihonRawDefaults[source.id];
      if (rawDefaults != null) {
        _mihonLoadedFilters[source.id] = [
          for (final j in rawDefaults) MihonFilter.fromJson(j),
        ];
        _mihonFilterVersions[source.id] =
            (_mihonFilterVersions[source.id] ?? 0) + 1;
      }
    });
    _revision.value++;
  }

  Widget _buildSourceChooser(BuildContext context) {
    final colors = context.komaColors;
    final dividerColor =
        context.komaHairline(Colors.white.withValues(alpha: 0.07));

    if (widget.mihonSources.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Text(
          'Install an extension in Profile > Extensions to filter remote catalogs.',
          style: context.komaText.bodySmall.copyWith(color: colors.textMuted),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
          child: Text(
            'Pick a specific source to filter its catalog.',
            style: context.komaText.bodySmall.copyWith(
              color: colors.textMuted,
            ),
          ),
        ),
        Divider(height: 1, thickness: 1, color: dividerColor),
        Flexible(
          child: ListView.separated(
            shrinkWrap: true,
            padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 16,
            ),
            itemCount: widget.mihonSources.length,
            separatorBuilder: (_, _) => Divider(
              height: 1,
              thickness: 1,
              indent: 64,
              endIndent: 20,
              color: dividerColor,
            ),
            itemBuilder: (context, index) {
              final source = widget.mihonSources[index];
              final activeCount = _mihonActiveCounts[source.id] ?? 0;
              return _SourcePickerRow(
                title: source.name,
                subtitle: activeCount > 0
                    ? '$activeCount ${activeCount == 1 ? 'filter' : 'filters'} active'
                    : null,
                leading: SourceLogo(
                  sourceId: source.id,
                  size: 34,
                  borderRadius: 10,
                ),
                selected: _selectedSourceId == source.id,
                onTap: () => _selectSource(source),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildFilterBody(BuildContext context, MihonSourceAdapter source) {
    final colors = context.komaColors;
    final error = _mihonErrors[source.id];
    final filters = _mihonLoadedFilters[source.id];
    final loading =
        _mihonLoading.contains(source.id) || (error == null && filters == null);
    final version = _mihonFilterVersions[source.id] ?? 0;

    if (loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: colors.primary,
            ),
          ),
        ),
      );
    }
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Could not load filters: $error',
              style:
                  context.komaText.bodySmall.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () => _queueMihonFilters(source, force: true),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    if (filters == null || filters.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${source.name} does not expose search filters.',
              style:
                  context.komaText.bodySmall.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () => _queueMihonFilters(source, force: true),
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }
    return Flexible(
      child: RepaintBoundary(
        child: MihonFilterList(
          key: ValueKey('mihon-filters-${source.id}-$version'),
          filters: filters,
          scrollable: true,
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          onChanged: () {
            final serialized = [for (final f in filters) f.toJson()];
            final defaults = _mihonRawDefaults[source.id];
            final count =
                mihonActiveFilterCount(serialized, defaults: defaults);
            if (count > 0) {
              _mihonDraft[source.id] = serialized;
              _mihonActiveCounts[source.id] = count;
            } else {
              _mihonDraft.remove(source.id);
              _mihonActiveCounts.remove(source.id);
            }
            _revision.value++;
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final source = _activeSource;
    final showChooser = _pickingSource || source == null;
    final dividerColor =
        context.komaHairline(Colors.white.withValues(alpha: 0.08));

    return KomaGlassSheet(
      title: showChooser ? 'Filter by source' : 'Filters',
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      trailingAction: showChooser
          ? null
          : ValueListenableBuilder<int>(
              valueListenable: _revision,
              builder: (_, _, _) => _activeSourceFilterCount > 0
                  ? TextButton(
                      onPressed: _clearActiveSource,
                      child: Text(
                        'Reset',
                        style: context.komaText.label.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
      footer: showChooser
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              child: Row(
                children: [
                  if (widget.onSaveSearch != null) ...[
                    OutlinedButton.icon(
                      onPressed: () {
                        final draft = List<Map<String, dynamic>>.from(
                          _mihonDraft[source.id] ?? const [],
                        );
                        Navigator.of(context).pop();
                        widget.onSaveSearch!(source.id, draft);
                      },
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(84, 48),
                        foregroundColor: colors.textPrimary,
                        side: BorderSide(
                          color: context.komaHairline(
                            Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                      label: const Text('Save'),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: PressableScale(
                      onTap: () {
                        widget.onApply(
                          source.id,
                          Map<String, List<Map<String, dynamic>>>.from(_mihonDraft),
                          Map<String, int>.from(_mihonActiveCounts),
                        );
                        Navigator.of(context).pop();
                      },
                      child: Container(
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          'Apply',
                          style: context.komaText.button.copyWith(
                            color: colors.onPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
      child: showChooser
          ? _buildSourceChooser(context)
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Flat source bar directly on the sheet canvas — no nested card.
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: widget.mihonSources.length > 1
                        ? () => setState(() => _pickingSource = true)
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                      child: Row(
                        children: [
                          SourceLogo(
                            sourceId: source.id,
                            size: 28,
                            borderRadius: 8,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              source.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.komaText.body.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                          ValueListenableBuilder<int>(
                            valueListenable: _revision,
                            builder: (_, _, _) {
                              final count = _activeSourceFilterCount;
                              if (count <= 0) return const SizedBox.shrink();
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Text(
                                  '$count active',
                                  style: context.komaText.meta.copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              );
                            },
                          ),
                          if (widget.mihonSources.length > 1)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Change',
                                  style: context.komaText.meta.copyWith(
                                    color: colors.textMuted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 18,
                                  color: colors.textMuted,
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Divider(height: 1, thickness: 1, color: dividerColor),
                _buildFilterBody(context, source),
              ],
            ),
    );
  }
}
