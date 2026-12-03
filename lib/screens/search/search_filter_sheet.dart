part of 'search_screen.dart';

/// Adaptive per-source filter sheet for installed community extensions.
class _FilterSheet extends StatefulWidget {
  const _FilterSheet({
    required this.scope,
    required this.mihonSources,
    required this.mihonFilters,
    required this.mihonCounts,
    required this.onApply,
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

  late String _scope = widget.scope;

  late final Set<String> _collapsedSources = {
    if (_scope == 'all')
      for (final s in widget.mihonSources) s.id,
  };

  int get _activeTotal {
    var total = 0;
    for (final count in _mihonActiveCounts.values) {
      total += count;
    }
    return total;
  }

  List<MihonSourceAdapter> get _mihonInScope {
    if (_scope.startsWith('mihon_')) {
      return [
        for (final source in widget.mihonSources)
          if (source.id == _scope) source,
      ];
    }
    return _scope == 'all' ? widget.mihonSources : const [];
  }

  @override
  void initState() {
    super.initState();
    _mihonActiveCounts.addAll(widget.mihonCounts.value);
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
      for (final source in _mihonInScope) {
        if (!_collapsedSources.contains(source.id)) {
          _queueMihonFilters(source);
        }
      }
    });
  }

  void _selectScope(String scope) {
    if (scope == _scope) return;
    setState(() {
      _scope = scope;
      if (scope != 'all') {
        _collapsedSources.remove(scope);
      }
    });
    for (final source in _mihonInScope) {
      if (!_collapsedSources.contains(source.id)) {
        _queueMihonFilters(source);
      }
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

  Future<void> _loadMihonFilters(MihonSourceAdapter source,
      {bool force = false}) async {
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
      final fetch = await source.service.getFilters(source.sourceId);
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

  void _toggleSourceCard(String id) {
    setState(() {
      if (_collapsedSources.contains(id)) {
        _collapsedSources.remove(id);
        for (final s in _mihonInScope) {
          if (s.id == id) {
            _queueMihonFilters(s);
            break;
          }
        }
      } else {
        _collapsedSources.add(id);
      }
    });
  }

  void _clearAll() {
    setState(() {
      _mihonDraft.clear();
      _mihonActiveCounts.clear();
      for (final source in widget.mihonSources) {
        final rawDefaults = _mihonRawDefaults[source.id];
        if (rawDefaults != null) {
          _mihonLoadedFilters[source.id] = [
            for (final j in rawDefaults) MihonFilter.fromJson(j),
          ];
          _mihonFilterVersions[source.id] =
              (_mihonFilterVersions[source.id] ?? 0) + 1;
        }
      }
    });
    _revision.value++;
  }

  Widget _buildMihonSection(MihonSourceAdapter source) {
    final colors = context.komaColors;
    final expanded = !_collapsedSources.contains(source.id);
    final loading = _mihonLoading.contains(source.id);
    final error = _mihonErrors[source.id];
    final filters = _mihonLoadedFilters[source.id];
    final version = _mihonFilterVersions[source.id] ?? 0;

    return _SectionCard(
      sourceId: source.id,
      title: source.name,
      subtitle: 'Extension filters',
      expanded: expanded,
      activeCount: _mihonActiveCounts[source.id] ?? 0,
      countRevision: _revision,
      countOf: () => _mihonActiveCounts[source.id] ?? 0,
      onToggle: _scope == 'all' ? () => _toggleSourceCard(source.id) : null,
      childBuilder: (context) {
        if (loading) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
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
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Could not load filters: $error',
                  style: context.komaText.bodySmall
                      .copyWith(color: colors.textMuted),
                ),
                const SizedBox(height: 8),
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
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '${source.name} does not expose search filters.',
              style:
                  context.komaText.bodySmall.copyWith(color: colors.textMuted),
            ),
          );
        }
        return MihonFilterList(
          key: ValueKey('mihon-filters-${source.id}-$version'),
          filters: filters,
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
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final mihonSources = _mihonInScope;

    return KomaGlassSheet(
      title: 'Filters',
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      trailingAction: ValueListenableBuilder<int>(
        valueListenable: _revision,
        builder: (_, _, _) => _activeTotal > 0
            ? TextButton(
                onPressed: _clearAll,
                child: Text(
                  'Clear all',
                  style: context.komaText.label.copyWith(
                    color: colors.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              )
            : const SizedBox.shrink(),
      ),
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
        child: SizedBox(
          width: double.infinity,
          child: PressableScale(
            onTap: () {
              widget.onApply(
                _scope,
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
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.mihonSources.isNotEmpty) ...[
            SingleChildScrollView(
              key: const ValueKey('search_filter_scope_row'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Row(
                children: [
                  _ScopeChip(
                    label: 'All',
                    leading: const Icon(Icons.public_rounded, size: 15),
                    selected: _scope == 'all',
                    onTap: () => _selectScope('all'),
                  ),
                  for (final s in widget.mihonSources) ...[
                    const SizedBox(width: 8),
                    _ScopeChip(
                      label: s.name,
                      leading: SourceLogo(sourceId: s.id, size: 15),
                      selected: _scope == s.id,
                      onTap: () => _selectScope(s.id),
                    ),
                  ],
                ],
              ),
            ),
          ],
          Flexible(
            child: mihonSources.isEmpty
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    child: Text(
                      'Install an extension in Profile > Extensions to filter remote catalogs.',
                      style: context.komaText.bodySmall
                          .copyWith(color: colors.textMuted),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                    itemCount: mihonSources.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (_, index) =>
                        _buildMihonSection(mihonSources[index]),
                  ),
          ),
        ],
      ),
    );
  }
}
