import 'package:flutter/material.dart';
import '../../models/reader_background_color.dart';
import '../../models/reader_color_filter.dart';
import '../../models/reader_mode.dart';
import '../../models/reader_scale_type.dart';
import '../../models/reader_spread_mode.dart';
import '../../models/reader_tap_zone_layout.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/reader_mode_icon.dart';

/// Modal bottom sheet widget providing Mihon-inspired customizability
/// for reading mode, scale/fit, canvas background, HUD, and gestures.
class ReaderSettingsSheet extends StatefulWidget {
  const ReaderSettingsSheet({
    super.key,
    required this.currentMode,
    required this.hasModeOverride,
    required this.currentScaleType,
    required this.currentBackgroundColor,
    required this.dim,
    required this.warmth,
    required this.showPageNumber,
    required this.showBattery,
    required this.showClock,
    required this.tapPaging,
    required this.invertTaps,
    required this.volumePaging,
    required this.invertVolume,
    this.doubleTapZoom = 2.0,
    this.verticalPageGap = 0.0,
    this.cropBorders = false,
    this.spreadMode = ReaderSpreadMode.smartPan,
    this.autoDownloadNext = false,
    this.autoDownloadWifiOnly = true,
    this.tapZoneLayout = ReaderTapZoneLayout.rightAndLeft,
    this.colorFilter = ReaderColorFilter.none,
    required this.onModeChanged,
    required this.onResetMode,
    required this.onScaleTypeChanged,
    required this.onBackgroundColorChanged,
    required this.onDimChanged,
    required this.onWarmthChanged,
    required this.onShowPageNumberChanged,
    required this.onShowBatteryChanged,
    required this.onShowClockChanged,
    required this.onTapPagingChanged,
    required this.onInvertTapsChanged,
    required this.onVolumePagingChanged,
    required this.onInvertVolumeChanged,
    this.onDoubleTapZoomChanged,
    this.onVerticalPageGapChanged,
    this.onCropBordersChanged,
    this.onSpreadModeChanged,
    this.onAutoDownloadNextChanged,
    this.onAutoDownloadWifiOnlyChanged,
    this.onTapZoneLayoutChanged,
    this.onColorFilterChanged,
  });

  final ReaderMode currentMode;
  final bool hasModeOverride;
  final ReaderScaleType currentScaleType;
  final ReaderBackgroundColor currentBackgroundColor;
  final double dim;
  final double warmth;
  final bool showPageNumber;
  final bool showBattery;
  final bool showClock;
  final bool tapPaging;
  final bool invertTaps;
  final bool volumePaging;
  final bool invertVolume;
  final double doubleTapZoom;
  final double verticalPageGap;
  final bool cropBorders;
  final ReaderSpreadMode spreadMode;
  final bool autoDownloadNext;
  final bool autoDownloadWifiOnly;
  final ReaderTapZoneLayout tapZoneLayout;
  final ReaderColorFilter colorFilter;

  final ValueChanged<ReaderMode> onModeChanged;
  final VoidCallback onResetMode;
  final ValueChanged<ReaderScaleType> onScaleTypeChanged;
  final ValueChanged<ReaderBackgroundColor> onBackgroundColorChanged;
  final ValueChanged<double> onDimChanged;
  final ValueChanged<double> onWarmthChanged;
  final ValueChanged<bool> onShowPageNumberChanged;
  final ValueChanged<bool> onShowBatteryChanged;
  final ValueChanged<bool> onShowClockChanged;
  final ValueChanged<bool> onTapPagingChanged;
  final ValueChanged<bool> onInvertTapsChanged;
  final ValueChanged<bool> onVolumePagingChanged;
  final ValueChanged<bool> onInvertVolumeChanged;
  final ValueChanged<double>? onDoubleTapZoomChanged;
  final ValueChanged<double>? onVerticalPageGapChanged;
  final ValueChanged<bool>? onCropBordersChanged;
  final ValueChanged<ReaderSpreadMode>? onSpreadModeChanged;
  final ValueChanged<bool>? onAutoDownloadNextChanged;
  final ValueChanged<bool>? onAutoDownloadWifiOnlyChanged;
  final ValueChanged<ReaderTapZoneLayout>? onTapZoneLayoutChanged;
  final ValueChanged<ReaderColorFilter>? onColorFilterChanged;

  @override
  State<ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<ReaderSettingsSheet>
    with SingleTickerProviderStateMixin {
  static const int _tabCount = 3;

  int _activeTab = 0;

  /// One controller drives both the TabBar indicator and the TabBarView body
  /// for traditional side-by-side horizontal swipe navigation.
  late final TabController _tabController;

  late ReaderMode _mode;
  late bool _hasOverride;
  late ReaderScaleType _scaleType;
  late ReaderBackgroundColor _bgColor;
  late double _dim;
  late double _warmth;
  late bool _showPageNumber;
  late bool _showBattery;
  late bool _showClock;
  late bool _tapPaging;
  late bool _invertTaps;
  late bool _volumePaging;
  late bool _invertVolume;
  late double _doubleTapZoom;
  late double _verticalPageGap;
  late bool _cropBorders;
  late ReaderSpreadMode _spreadMode;
  late bool _autoDownloadNext;
  late bool _autoDownloadWifiOnly;
  late ReaderTapZoneLayout _tapZoneLayout;
  late ReaderColorFilter _colorFilter;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabCount, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging || !mounted) return;
      if (_tabController.index != _activeTab) {
        setState(() => _activeTab = _tabController.index);
      }
    });
    _mode = widget.currentMode;
    _hasOverride = widget.hasModeOverride;
    _scaleType = widget.currentScaleType;
    _bgColor = widget.currentBackgroundColor;
    _dim = widget.dim;
    _warmth = widget.warmth;
    _showPageNumber = widget.showPageNumber;
    _showBattery = widget.showBattery;
    _showClock = widget.showClock;
    _tapPaging = widget.tapPaging;
    _invertTaps = widget.invertTaps;
    _volumePaging = widget.volumePaging;
    _invertVolume = widget.invertVolume;
    _doubleTapZoom = widget.doubleTapZoom.clamp(1.25, 3.0);
    _verticalPageGap = widget.verticalPageGap.clamp(0.0, 32.0);
    _cropBorders = widget.cropBorders;
    _spreadMode = widget.spreadMode;
    _autoDownloadNext = widget.autoDownloadNext;
    _autoDownloadWifiOnly = widget.autoDownloadWifiOnly;
    _tapZoneLayout = widget.tapZoneLayout;
    _colorFilter = widget.colorFilter;
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  /// Taps on the TabBar animate the controller.
  void _goToTab(int index) {
    if (index == _activeTab) return;
    setState(() => _activeTab = index);
    if (!_tabController.indexIsChanging) {
      _tabController.animateTo(
        index,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void didUpdateWidget(covariant ReaderSettingsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Only sync local state when the parent explicitly supplies a new value;
    // dragging a modal bottom sheet rebuilds the route builder with the initial
    // captured parameters, which must never overwrite live in-sheet toggles.
    if (widget.currentMode != oldWidget.currentMode) {
      _mode = widget.currentMode;
    }
    if (widget.hasModeOverride != oldWidget.hasModeOverride) {
      _hasOverride = widget.hasModeOverride;
    }
    if (widget.currentScaleType != oldWidget.currentScaleType) {
      _scaleType = widget.currentScaleType;
    }
    if (widget.currentBackgroundColor != oldWidget.currentBackgroundColor) {
      _bgColor = widget.currentBackgroundColor;
    }
    if (widget.dim != oldWidget.dim) _dim = widget.dim;
    if (widget.warmth != oldWidget.warmth) _warmth = widget.warmth;
    if (widget.showPageNumber != oldWidget.showPageNumber) {
      _showPageNumber = widget.showPageNumber;
    }
    if (widget.showBattery != oldWidget.showBattery) {
      _showBattery = widget.showBattery;
    }
    if (widget.showClock != oldWidget.showClock) {
      _showClock = widget.showClock;
    }
    if (widget.tapPaging != oldWidget.tapPaging) {
      _tapPaging = widget.tapPaging;
    }
    if (widget.invertTaps != oldWidget.invertTaps) {
      _invertTaps = widget.invertTaps;
    }
    if (widget.volumePaging != oldWidget.volumePaging) {
      _volumePaging = widget.volumePaging;
    }
    if (widget.invertVolume != oldWidget.invertVolume) {
      _invertVolume = widget.invertVolume;
    }
    if (widget.doubleTapZoom != oldWidget.doubleTapZoom) {
      _doubleTapZoom = widget.doubleTapZoom.clamp(1.25, 3.0);
    }
    if (widget.verticalPageGap != oldWidget.verticalPageGap) {
      _verticalPageGap = widget.verticalPageGap.clamp(0.0, 32.0);
    }
    if (widget.cropBorders != oldWidget.cropBorders) {
      _cropBorders = widget.cropBorders;
    }
    if (widget.spreadMode != oldWidget.spreadMode) {
      _spreadMode = widget.spreadMode;
    }
    if (widget.autoDownloadNext != oldWidget.autoDownloadNext) {
      _autoDownloadNext = widget.autoDownloadNext;
    }
    if (widget.autoDownloadWifiOnly != oldWidget.autoDownloadWifiOnly) {
      _autoDownloadWifiOnly = widget.autoDownloadWifiOnly;
    }
    if (widget.tapZoneLayout != oldWidget.tapZoneLayout) {
      _tapZoneLayout = widget.tapZoneLayout;
    }
    if (widget.colorFilter != oldWidget.colorFilter) {
      _colorFilter = widget.colorFilter;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return KomaGlassSheet(
      title: 'Reader settings',
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar.secondary(
            controller: _tabController,
            dividerColor: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.06),
            indicatorColor: colors.primary,
            indicatorWeight: 2.5,
            labelColor: colors.primary,
            unselectedLabelColor: colors.textMuted,
            labelStyle: context.komaText.bodySmallStrong.copyWith(
              fontWeight: FontWeight.w700,
            ),
            unselectedLabelStyle: context.komaText.bodySmallStrong,
            tabs: const [
              Tab(text: 'Mode'),
              Tab(text: 'Display'),
              Tab(text: 'Navigation'),
            ],
            onTap: _goToTab,
          ),
          // Traditional TabBarView: swipe horizontally to see adjacent tabs side-by-side
          // at 1:1 translation, synchronized with the TabBar indicator above.
          Flexible(
            child: TabBarView(
              controller: _tabController,
              children: [
                SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  child: _buildModeTab(colors),
                ),
                SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  child: _buildDisplayTab(colors),
                ),
                SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                  child: _buildNavigationTab(colors),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, KomaColors colors) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8, top: 4),
      child: Text(
        title,
        style: context.komaText.eyebrow,
      ),
    );
  }

  Widget _buildModeTab(KomaColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionHeader('READING DIRECTION', colors),
        Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final mode in ReaderMode.values)
                InkWell(
                  onTap: () {
                    setState(() => _mode = mode);
                    widget.onModeChanged(mode);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(
                      children: [
                        ReaderModeIcon(
                          mode: mode,
                          size: 22,
                          color: mode == _mode ? colors.primary : colors.textMuted,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Text(
                            mode.label,
                            style: context.komaText.bodyStrong.copyWith(
                              fontWeight: mode == _mode ? FontWeight.w700 : FontWeight.w500,
                              color: mode == _mode ? colors.primary : colors.textPrimary,
                            ),
                          ),
                        ),
                        if (mode == _mode)
                          Icon(Icons.check_rounded, size: 20, color: colors.primary),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_hasOverride) ...[
          const SizedBox(height: 10),
          Material(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () {
                setState(() => _hasOverride = false);
                widget.onResetMode();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(
                  children: [
                    Icon(Icons.restart_alt_rounded, size: 21, color: colors.textMuted),
                    const SizedBox(width: 14),
                    Text(
                      'Reset to default',
                      style: context.komaText.bodyStrong,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        _buildSectionHeader('PAGE FIT / SCALE', colors),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final scale in ReaderScaleType.values)
              Material(
                color: _scaleType == scale
                    ? colors.primary.withValues(alpha: 0.16)
                    : colors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: _scaleType == scale
                        ? colors.primary
                        : Colors.white.withValues(alpha: 0.08),
                    width: _scaleType == scale ? 1.5 : 1.0,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(() => _scaleType = scale);
                    widget.onScaleTypeChanged(scale);
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    child: Text(
                      scale.label,
                      style: context.komaText.bodySmallStrong.copyWith(
                        fontWeight: _scaleType == scale ? FontWeight.w700 : FontWeight.w500,
                        color: _scaleType == scale ? colors.primary : colors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('DOUBLE-TAP ZOOM', colors),
        Container(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.zoom_in_rounded, size: 20, color: colors.textMuted),
              const SizedBox(width: 12),
              SizedBox(
                width: 58,
                child: Text(
                  'Zoom',
                  style: context.komaText.bodySmallStrong,
                ),
              ),
              Expanded(
                child: Slider(
                  key: const ValueKey('reader_double_tap_zoom_slider'),
                  value: _doubleTapZoom,
                  min: 1.25,
                  max: 3.0,
                  divisions: 7,
                  onChanged: (v) {
                    final snapped = (v * 4).round() / 4;
                    setState(() => _doubleTapZoom = snapped);
                    widget.onDoubleTapZoomChanged?.call(snapped);
                  },
                ),
              ),
              SizedBox(
                width: 42,
                child: Text(
                  '${_formatZoom(_doubleTapZoom)}×',
                  textAlign: TextAlign.end,
                  style: context.komaText.label.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('VERTICAL PAGE GAP', colors),
        Container(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.view_day_outlined, size: 20, color: colors.textMuted),
              const SizedBox(width: 12),
              SizedBox(
                width: 58,
                child: Text(
                  'Gap',
                  style: context.komaText.bodySmallStrong,
                ),
              ),
              Expanded(
                child: Slider(
                  key: const ValueKey('reader_vertical_gap_slider'),
                  value: _verticalPageGap,
                  min: 0.0,
                  max: 32.0,
                  divisions: 8,
                  onChanged: (v) {
                    final snapped = (v / 4).round() * 4.0;
                    setState(() => _verticalPageGap = snapped);
                    widget.onVerticalPageGapChanged?.call(snapped);
                  },
                ),
              ),
              SizedBox(
                width: 42,
                child: Text(
                  _verticalPageGap <= 0 ? 'None' : '${_verticalPageGap.round()}px',
                  textAlign: TextAlign.end,
                  style: context.komaText.label.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('DOUBLE-PAGE SPREADS', colors),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final spread in ReaderSpreadMode.values)
              Material(
                color: _spreadMode == spread
                    ? colors.primary.withValues(alpha: 0.16)
                    : colors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: _spreadMode == spread
                        ? colors.primary
                        : Colors.white.withValues(alpha: 0.08),
                    width: _spreadMode == spread ? 1.5 : 1.0,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(() => _spreadMode = spread);
                    widget.onSpreadModeChanged?.call(spread);
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    child: Text(
                      spread.label,
                      style: context.komaText.bodySmallStrong.copyWith(
                        fontWeight: _spreadMode == spread ? FontWeight.w700 : FontWeight.w500,
                        color: _spreadMode == spread ? colors.primary : colors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('PAGE TRIMMING', colors),
        Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
          ),
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile(
            key: const ValueKey('reader_crop_borders_switch'),
            secondary: Icon(Icons.crop_rounded, size: 20, color: colors.textMuted),
            title: Text(
              'Crop page borders',
              style: context.komaText.bodySmallStrong,
            ),
            subtitle: Text(
              'Trim uniform white or black scan margins',
              style: context.komaText.label.copyWith(color: colors.textMuted),
            ),
            value: _cropBorders,
            onChanged: (v) {
              setState(() => _cropBorders = v);
              widget.onCropBordersChanged?.call(v);
            },
          ),
        ),
      ],
    );
  }

  String _formatZoom(double value) {
    final formatted = value.toStringAsFixed(2);
    if (formatted.endsWith('0')) {
      return value.toStringAsFixed(1);
    }
    return formatted;
  }

  Widget _buildDisplayTab(KomaColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionHeader('CANVAS BACKGROUND', colors),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final bg in ReaderBackgroundColor.values)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Material(
                    color: colors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                      side: BorderSide(
                        color: _bgColor == bg
                            ? colors.primary
                            : Colors.white.withValues(alpha: 0.08),
                        width: _bgColor == bg ? 1.5 : 1.0,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () {
                        setState(() => _bgColor = bg);
                        widget.onBackgroundColorChanged(bg);
                      },
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 72, minHeight: 68),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: bg.color,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.25),
                                  width: 1.0,
                                ),
                              ),
                              child: _bgColor == bg
                                  ? Icon(
                                      Icons.check_rounded,
                                      size: 16,
                                      color: bg == ReaderBackgroundColor.white
                                          ? Colors.black
                                          : Colors.white,
                                    )
                                  : null,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              bg.label,
                              style: context.komaText.meta.copyWith(
                                fontWeight: _bgColor == bg ? FontWeight.w700 : FontWeight.w500,
                                color: _bgColor == bg ? colors.primary : colors.textPrimary,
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
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('LIGHTING & COMFORT', colors),
        Container(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Column(
            children: [
              _buildSliderRow(
                icon: Icons.dark_mode_outlined,
                label: 'Dim',
                value: _dim,
                colors: colors,
                onChanged: (v) {
                  setState(() => _dim = v);
                  widget.onDimChanged(v);
                },
              ),
              const Divider(height: 12, thickness: 0.5, color: Colors.white12),
              _buildSliderRow(
                icon: Icons.wb_incandescent_outlined,
                label: 'Warmth',
                value: _warmth,
                colors: colors,
                onChanged: (v) {
                  setState(() => _warmth = v);
                  widget.onWarmthChanged(v);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('READING HUD', colors),
        Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: Text('Page numbers', style: context.komaText.bodyStrong),
                subtitle: Text('Displays current page indicator at bottom center', style: context.komaText.meta),
                value: _showPageNumber,
                onChanged: (v) {
                  setState(() => _showPageNumber = v);
                  widget.onShowPageNumberChanged(v);
                },
              ),
              const Divider(height: 1, thickness: 0.5, color: Colors.white12),
              SwitchListTile(
                title: Text('Battery status', style: context.komaText.bodyStrong),
                subtitle: Text('Displays device battery percentage in HUD', style: context.komaText.meta),
                value: _showBattery,
                onChanged: (v) {
                  setState(() => _showBattery = v);
                  widget.onShowBatteryChanged(v);
                },
              ),
              const Divider(height: 1, thickness: 0.5, color: Colors.white12),
              SwitchListTile(
                title: Text('Current time', style: context.komaText.bodyStrong),
                subtitle: Text('Displays live clock in HUD', style: context.komaText.meta),
                value: _showClock,
                onChanged: (v) {
                  setState(() => _showClock = v);
                  widget.onShowClockChanged(v);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('COLOR FILTER', colors),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final filter in ReaderColorFilter.values)
              Material(
                color: _colorFilter == filter
                    ? colors.primary.withValues(alpha: 0.16)
                    : colors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: _colorFilter == filter
                        ? colors.primary
                        : Colors.white.withValues(alpha: 0.08),
                    width: _colorFilter == filter ? 1.5 : 1.0,
                  ),
                ),
                child: InkWell(
                  key: ValueKey('reader_color_filter_${filter.name}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(() => _colorFilter = filter);
                    widget.onColorFilterChanged?.call(filter);
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 11),
                    child: Text(
                      filter.label,
                      style: context.komaText.bodySmallStrong.copyWith(
                        fontWeight: _colorFilter == filter
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: _colorFilter == filter
                            ? colors.primary
                            : colors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildNavigationTab(KomaColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionHeader('TOUCH NAVIGATION', colors),
        Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: Text('Tap edges to turn pages', style: context.komaText.bodyStrong),
                subtitle: Text('Paged modes only. Center toggles the controls.', style: context.komaText.meta),
                value: _tapPaging,
                onChanged: (v) {
                  setState(() => _tapPaging = v);
                  widget.onTapPagingChanged(v);
                },
              ),
              const Divider(height: 1, thickness: 0.5, color: Colors.white12),
              SwitchListTile(
                title: Text('Invert tap zones', style: context.komaText.bodyStrong),
                subtitle: Text('Flips left and right advance edges', style: context.komaText.meta),
                value: _invertTaps,
                onChanged: (v) {
                  setState(() => _invertTaps = v);
                  widget.onInvertTapsChanged(v);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('TAP ZONE LAYOUT', colors),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final layout in ReaderTapZoneLayout.values)
              Material(
                color: _tapZoneLayout == layout
                    ? colors.primary.withValues(alpha: 0.16)
                    : colors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: _tapZoneLayout == layout
                        ? colors.primary
                        : Colors.white.withValues(alpha: 0.08),
                    width: _tapZoneLayout == layout ? 1.5 : 1.0,
                  ),
                ),
                child: InkWell(
                  key: ValueKey('reader_tap_zone_${layout.name}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(() => _tapZoneLayout = layout);
                    widget.onTapZoneLayoutChanged?.call(layout);
                  },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 11),
                    child: Text(
                      layout.label,
                      style: context.komaText.bodySmallStrong.copyWith(
                        fontWeight: _tapZoneLayout == layout
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: _tapZoneLayout == layout
                            ? colors.primary
                            : colors.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('HARDWARE BUTTONS', colors),
        Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: Text('Volume keys turn pages', style: context.komaText.bodyStrong),
                subtitle: Text('Volume down advances pages or scrolls.', style: context.komaText.meta),
                value: _volumePaging,
                onChanged: (v) {
                  setState(() => _volumePaging = v);
                  widget.onVolumePagingChanged(v);
                },
              ),
              const Divider(height: 1, thickness: 0.5, color: Colors.white12),
              SwitchListTile(
                title: Text('Invert volume keys', style: context.komaText.bodyStrong),
                subtitle: Text('Flips volume up/down turning direction', style: context.komaText.meta),
                value: _invertVolume,
                onChanged: (v) {
                  setState(() => _invertVolume = v);
                  widget.onInvertVolumeChanged(v);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _buildSectionHeader('OFFLINE READING', colors),
        Material(
          color: colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                key: const ValueKey('reader_auto_download_next_switch'),
                title: Text('Auto-download next chapter', style: context.komaText.bodyStrong),
                subtitle: Text('Saves the next chapter locally while you read', style: context.komaText.meta),
                value: _autoDownloadNext,
                onChanged: (v) {
                  setState(() => _autoDownloadNext = v);
                  widget.onAutoDownloadNextChanged?.call(v);
                },
              ),
              if (_autoDownloadNext) ...[
                const Divider(height: 1, thickness: 0.5, color: Colors.white12),
                SwitchListTile(
                  key: const ValueKey('reader_auto_download_wifi_switch'),
                  title: Text('Wi-Fi only', style: context.komaText.bodyStrong),
                  subtitle: Text('Pause auto-downloads on mobile data', style: context.komaText.meta),
                  value: _autoDownloadWifiOnly,
                  onChanged: (v) {
                    setState(() => _autoDownloadWifiOnly = v);
                    widget.onAutoDownloadWifiOnlyChanged?.call(v);
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSliderRow({
    required IconData icon,
    required String label,
    required double value,
    required KomaColors colors,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        Icon(icon, size: 20, color: colors.textMuted),
        const SizedBox(width: 12),
        SizedBox(
          width: 68,
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: context.komaText.bodySmallStrong,
          ),
        ),
        Expanded(
          child: Slider(
            value: value,
            onChanged: onChanged,
          ),
        ),
        Text(
          '${(value * 100).round()}%',
          style: context.komaText.label.copyWith(
            fontWeight: FontWeight.w700,
            color: colors.textMuted,
          ),
        ),
      ],
    );
  }
}

/// Helper function to display [ReaderSettingsSheet] in a modal bottom sheet.
Future<void> showReaderSettingsSheet({
  required BuildContext context,
  required ReaderMode currentMode,
  required bool hasModeOverride,
  required ReaderScaleType scaleType,
  required ReaderBackgroundColor backgroundColor,
  required double dim,
  required double warmth,
  required bool showPageNumber,
  required bool showBattery,
  required bool showClock,
  required bool tapPaging,
  required bool invertTaps,
  required bool volumePaging,
  required bool invertVolume,
  double doubleTapZoom = 2.0,
  double verticalPageGap = 0.0,
  bool cropBorders = false,
  ReaderSpreadMode spreadMode = ReaderSpreadMode.smartPan,
  bool autoDownloadNext = false,
  bool autoDownloadWifiOnly = true,
  ReaderTapZoneLayout tapZoneLayout = ReaderTapZoneLayout.rightAndLeft,
  ReaderColorFilter colorFilter = ReaderColorFilter.none,
  required ValueChanged<ReaderMode> onModeSelected,
  required VoidCallback onResetMode,
  required ValueChanged<ReaderScaleType> onScaleSelected,
  required ValueChanged<ReaderBackgroundColor> onBackgroundColorChanged,
  required ValueChanged<double> onDimChanged,
  required ValueChanged<double> onWarmthChanged,
  required ValueChanged<bool> onShowPageNumberChanged,
  required ValueChanged<bool> onShowBatteryChanged,
  required ValueChanged<bool> onShowClockChanged,
  required ValueChanged<bool> onTapPagingChanged,
  required ValueChanged<bool> onInvertTapsChanged,
  required ValueChanged<bool> onVolumePagingChanged,
  required ValueChanged<bool> onInvertVolumeChanged,
  ValueChanged<double>? onDoubleTapZoomChanged,
  ValueChanged<double>? onVerticalPageGapChanged,
  ValueChanged<bool>? onCropBordersChanged,
  ValueChanged<ReaderSpreadMode>? onSpreadModeChanged,
  ValueChanged<bool>? onAutoDownloadNextChanged,
  ValueChanged<bool>? onAutoDownloadWifiOnlyChanged,
  ValueChanged<ReaderTapZoneLayout>? onTapZoneLayoutChanged,
  ValueChanged<ReaderColorFilter>? onColorFilterChanged,
}) {
  return showKomaSheetModal<void>(
    context: context,
    builder: (sheetContext) => ReaderSettingsSheet(
      currentMode: currentMode,
      hasModeOverride: hasModeOverride,
      currentScaleType: scaleType,
      currentBackgroundColor: backgroundColor,
      dim: dim,
      warmth: warmth,
      showPageNumber: showPageNumber,
      showBattery: showBattery,
      showClock: showClock,
      tapPaging: tapPaging,
      invertTaps: invertTaps,
      volumePaging: volumePaging,
      invertVolume: invertVolume,
      doubleTapZoom: doubleTapZoom,
      verticalPageGap: verticalPageGap,
      cropBorders: cropBorders,
      spreadMode: spreadMode,
      autoDownloadNext: autoDownloadNext,
      autoDownloadWifiOnly: autoDownloadWifiOnly,
      tapZoneLayout: tapZoneLayout,
      colorFilter: colorFilter,
      onModeChanged: onModeSelected,
      onResetMode: onResetMode,
      onScaleTypeChanged: onScaleSelected,
      onBackgroundColorChanged: onBackgroundColorChanged,
      onDimChanged: onDimChanged,
      onWarmthChanged: onWarmthChanged,
      onShowPageNumberChanged: onShowPageNumberChanged,
      onShowBatteryChanged: onShowBatteryChanged,
      onShowClockChanged: onShowClockChanged,
      onTapPagingChanged: onTapPagingChanged,
      onInvertTapsChanged: onInvertTapsChanged,
      onVolumePagingChanged: onVolumePagingChanged,
      onInvertVolumeChanged: onInvertVolumeChanged,
      onDoubleTapZoomChanged: onDoubleTapZoomChanged,
      onVerticalPageGapChanged: onVerticalPageGapChanged,
      onCropBordersChanged: onCropBordersChanged,
      onSpreadModeChanged: onSpreadModeChanged,
      onAutoDownloadNextChanged: onAutoDownloadNextChanged,
      onAutoDownloadWifiOnlyChanged: onAutoDownloadWifiOnlyChanged,
      onTapZoneLayoutChanged: onTapZoneLayoutChanged,
      onColorFilterChanged: onColorFilterChanged,
    ),
  );
}
