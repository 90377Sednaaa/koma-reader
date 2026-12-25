import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../models/reader_background_color.dart';
import '../../models/reader_color_filter.dart';
import '../../models/reader_double_tap_zoom_speed.dart';
import '../../models/reader_mode.dart';
import '../../models/reader_page_turn_feel.dart';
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
    this.defaultMode,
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
    this.pageTransitions = true,
    this.alwaysShowChapterTransition = true,
    this.controlsTapSensitivity = kDefaultControlsTapSensitivity,
    this.doubleTapZoomSpeed = ReaderDoubleTapZoomSpeed.fast,
    this.pageTurnFeel = ReaderPageTurnFeel.smooth,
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
    this.onPreviewTapZones,
    this.onColorFilterChanged,
    this.onPageTransitionsChanged,
    this.onAlwaysShowChapterTransitionChanged,
    this.onControlsTapSensitivityChanged,
    this.onDoubleTapZoomSpeedChanged,
    this.onPageTurnFeelChanged,
  });

  final ReaderMode currentMode;
  final bool hasModeOverride;
  final ReaderMode? defaultMode;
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
  final bool pageTransitions;
  final bool alwaysShowChapterTransition;
  final double controlsTapSensitivity;
  final ReaderDoubleTapZoomSpeed doubleTapZoomSpeed;
  final ReaderPageTurnFeel pageTurnFeel;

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
  final VoidCallback? onPreviewTapZones;
  final ValueChanged<ReaderColorFilter>? onColorFilterChanged;
  final ValueChanged<bool>? onPageTransitionsChanged;
  final ValueChanged<bool>? onAlwaysShowChapterTransitionChanged;
  final ValueChanged<double>? onControlsTapSensitivityChanged;
  final ValueChanged<ReaderDoubleTapZoomSpeed>? onDoubleTapZoomSpeedChanged;
  final ValueChanged<ReaderPageTurnFeel>? onPageTurnFeelChanged;

  @override
  State<ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<ReaderSettingsSheet>
    with SingleTickerProviderStateMixin {
  static const int _tabCount = 3;
  static const double _maxDim = 0.75;
  static const EdgeInsets _tabPadding = EdgeInsets.fromLTRB(20, 16, 20, 28);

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
  late bool _pageTransitions;
  late bool _alwaysShowChapterTransition;
  late double _controlsTapSensitivity;
  late ReaderDoubleTapZoomSpeed _doubleTapZoomSpeed;
  late ReaderPageTurnFeel _pageTurnFeel;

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
    _dim = widget.dim.clamp(0.0, _maxDim);
    _warmth = widget.warmth.clamp(0.0, 1.0);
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
    _pageTransitions = widget.pageTransitions;
    _alwaysShowChapterTransition = widget.alwaysShowChapterTransition;
    _controlsTapSensitivity = widget.controlsTapSensitivity.clamp(
      kMinControlsTapSensitivity,
      kMaxControlsTapSensitivity,
    );
    _doubleTapZoomSpeed = widget.doubleTapZoomSpeed;
    _pageTurnFeel = widget.pageTurnFeel;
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
    if (widget.dim != oldWidget.dim) _dim = widget.dim.clamp(0.0, _maxDim);
    if (widget.warmth != oldWidget.warmth) {
      _warmth = widget.warmth.clamp(0.0, 1.0);
    }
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
    if (widget.pageTransitions != oldWidget.pageTransitions) {
      _pageTransitions = widget.pageTransitions;
    }
    if (widget.alwaysShowChapterTransition !=
        oldWidget.alwaysShowChapterTransition) {
      _alwaysShowChapterTransition = widget.alwaysShowChapterTransition;
    }
    if (widget.controlsTapSensitivity != oldWidget.controlsTapSensitivity) {
      _controlsTapSensitivity = widget.controlsTapSensitivity.clamp(
        kMinControlsTapSensitivity,
        kMaxControlsTapSensitivity,
      );
    }
    if (widget.doubleTapZoomSpeed != oldWidget.doubleTapZoomSpeed) {
      _doubleTapZoomSpeed = widget.doubleTapZoomSpeed;
    }
    if (widget.pageTurnFeel != oldWidget.pageTurnFeel) {
      _pageTurnFeel = widget.pageTurnFeel;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    final screenHeight = MediaQuery.sizeOf(context).height;
    final sheetMaxHeight = math.min(
      screenHeight * 0.80,
      math.max(screenHeight * 0.64, 480.0),
    );

    return KomaGlassSheet(
      title: 'Reader settings',
      maxHeight: sheetMaxHeight,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TabBar.secondary(
            controller: _tabController,
            dividerColor: context.komaHairline(
              Colors.white.withValues(alpha: 0.08),
            ),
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
                  padding: _tabPadding,
                  child: _buildModeTab(colors),
                ),
                SingleChildScrollView(
                  padding: _tabPadding,
                  child: _buildDisplayTab(colors),
                ),
                SingleChildScrollView(
                  padding: _tabPadding,
                  child: _buildNavigationTab(colors),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color get _cardBorder => context.komaHairline(
        Colors.white.withValues(alpha: 0.08),
      );

  Widget _buildDivider() => Divider(
        height: 1,
        thickness: 0.6,
        indent: 16,
        endIndent: 16,
        color: _cardBorder,
      );

  Widget _buildCard(KomaColors colors, {required Widget child}) {
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: _cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  Widget _buildSectionHeader(
    String title,
    KomaColors colors, {
    Widget? trailing,
  }) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: context.komaText.eyebrow,
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  Widget _buildChoiceChip({
    Key? key,
    required String label,
    required bool selected,
    required KomaColors colors,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected
          ? colors.primary.withValues(alpha: 0.16)
          : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? colors.primary : _cardBorder,
          width: selected ? 1.5 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            widthFactor: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: context.komaText.bodySmallStrong.copyWith(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? colors.primary : colors.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSwitchTile({
    Key? key,
    IconData? icon,
    required String title,
    required String subtitle,
    required bool value,
    required KomaColors colors,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      key: key,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      secondary: icon != null
          ? Icon(icon, size: 20, color: colors.textMuted)
          : null,
      title: Text(title, style: context.komaText.bodyStrong),
      subtitle: Text(
        subtitle,
        style: context.komaText.meta.copyWith(color: colors.textMuted),
      ),
      value: value,
      onChanged: onChanged,
    );
  }

  Widget _buildModeTab(KomaColors colors) {
    final modes = ReaderMode.values;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionHeader('READING DIRECTION', colors),
        _buildCard(
          colors,
          child: Column(
            children: [
              for (var i = 0; i < modes.length; i++) ...[
                if (i > 0) _buildDivider(),
                InkWell(
                  onTap: () {
                    final mode = modes[i];
                    HapticFeedback.selectionClick();
                    setState(() {
                      _mode = mode;
                      _hasOverride = true;
                    });
                    widget.onModeChanged(mode);
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          ReaderModeIcon(
                            mode: modes[i],
                            size: 22,
                            color: modes[i] == _mode
                                ? colors.primary
                                : colors.textMuted,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              modes[i].label,
                              style: context.komaText.bodyStrong.copyWith(
                                fontWeight: modes[i] == _mode
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: modes[i] == _mode
                                    ? colors.primary
                                    : colors.textPrimary,
                              ),
                            ),
                          ),
                          if (modes[i] == _mode)
                            Icon(
                              Icons.check_rounded,
                              size: 20,
                              color: colors.primary,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_hasOverride) ...[
          const SizedBox(height: 10),
          _buildCard(
            colors,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  _hasOverride = false;
                  if (widget.defaultMode != null) {
                    _mode = widget.defaultMode!;
                  }
                });
                widget.onResetMode();
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.restart_alt_rounded,
                        size: 21,
                        color: colors.textMuted,
                      ),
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
          ),
        ],
        const SizedBox(height: 20),
        _buildSectionHeader('PAGE FIT / SCALE', colors),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final scale in ReaderScaleType.values)
              _buildChoiceChip(
                label: scale.label,
                selected: _scaleType == scale,
                colors: colors,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _scaleType = scale);
                  widget.onScaleTypeChanged(scale);
                },
              ),
          ],
        ),
        const SizedBox(height: 20),
        _buildSectionHeader('DOUBLE-TAP ZOOM', colors),
        _buildCard(
          colors,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: _buildSliderRow(
              sliderKey: const ValueKey('reader_double_tap_zoom_slider'),
              icon: Icons.zoom_in_rounded,
              label: 'Zoom',
              value: _doubleTapZoom,
              min: 1.25,
              max: 3.0,
              divisions: 7,
              valueLabel: '${_formatZoom(_doubleTapZoom)}×',
              colors: colors,
              onChanged: (v) {
                final snapped = (v * 4).round() / 4;
                setState(() => _doubleTapZoom = snapped);
                widget.onDoubleTapZoomChanged?.call(snapped);
              },
            ),
          ),
        ),
        const SizedBox(height: 20),
        _buildSectionHeader('VERTICAL PAGE GAP', colors),
        _buildCard(
          colors,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: _buildSliderRow(
              sliderKey: const ValueKey('reader_vertical_gap_slider'),
              icon: Icons.view_day_outlined,
              label: 'Gap',
              value: _verticalPageGap,
              min: 0.0,
              max: 32.0,
              divisions: 8,
              valueLabel: _verticalPageGap <= 0
                  ? 'None'
                  : '${_verticalPageGap.round()}px',
              colors: colors,
              onChanged: (v) {
                final snapped = (v / 4).round() * 4.0;
                setState(() => _verticalPageGap = snapped);
                widget.onVerticalPageGapChanged?.call(snapped);
              },
            ),
          ),
        ),
        const SizedBox(height: 20),
        _buildSectionHeader('DOUBLE-PAGE SPREADS', colors),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final spread in ReaderSpreadMode.values)
              _buildChoiceChip(
                label: spread.label,
                selected: _spreadMode == spread,
                colors: colors,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _spreadMode = spread);
                  widget.onSpreadModeChanged?.call(spread);
                },
              ),
          ],
        ),
        const SizedBox(height: 20),
        _buildSectionHeader('PAGE TRIMMING', colors),
        _buildCard(
          colors,
          child: _buildSwitchTile(
            key: const ValueKey('reader_crop_borders_switch'),
            icon: Icons.crop_rounded,
            title: 'Crop page borders',
            subtitle: 'Trim uniform white or black scan margins',
            value: _cropBorders,
            colors: colors,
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
    final backgrounds = ReaderBackgroundColor.values;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionHeader('CANVAS BACKGROUND', colors),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < backgrounds.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                _buildBackgroundSwatch(backgrounds[i], colors),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        _buildSectionHeader('LIGHTING & COMFORT', colors),
        _buildCard(
          colors,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              children: [
                _buildSliderRow(
                  icon: Icons.dark_mode_outlined,
                  label: 'Dim',
                  value: _dim,
                  min: 0.0,
                  max: _maxDim,
                  valueLabel: '${(_dim * 100).round()}%',
                  colors: colors,
                  onChanged: (v) {
                    setState(() => _dim = v);
                    widget.onDimChanged(v);
                  },
                ),
                Divider(height: 8, thickness: 0.6, color: _cardBorder),
                _buildSliderRow(
                  icon: Icons.wb_incandescent_outlined,
                  label: 'Warmth',
                  value: _warmth,
                  min: 0.0,
                  max: 1.0,
                  valueLabel: '${(_warmth * 100).round()}%',
                  colors: colors,
                  onChanged: (v) {
                    setState(() => _warmth = v);
                    widget.onWarmthChanged(v);
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        _buildSectionHeader('READING HUD', colors),
        _buildCard(
          colors,
          child: Column(
            children: [
              _buildSwitchTile(
                title: 'Page numbers',
                subtitle: 'Displays current page indicator at bottom center',
                value: _showPageNumber,
                colors: colors,
                onChanged: (v) {
                  setState(() => _showPageNumber = v);
                  widget.onShowPageNumberChanged(v);
                },
              ),
              _buildDivider(),
              _buildSwitchTile(
                title: 'Battery status',
                subtitle: 'Displays device battery percentage in HUD',
                value: _showBattery,
                colors: colors,
                onChanged: (v) {
                  setState(() => _showBattery = v);
                  widget.onShowBatteryChanged(v);
                },
              ),
              _buildDivider(),
              _buildSwitchTile(
                title: 'Current time',
                subtitle: 'Displays live clock in HUD',
                value: _showClock,
                colors: colors,
                onChanged: (v) {
                  setState(() => _showClock = v);
                  widget.onShowClockChanged(v);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _buildSectionHeader('COLOR FILTER', colors),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final filter in ReaderColorFilter.values)
              _buildChoiceChip(
                key: ValueKey('reader_color_filter_${filter.name}'),
                label: filter.label,
                selected: _colorFilter == filter,
                colors: colors,
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _colorFilter = filter);
                  widget.onColorFilterChanged?.call(filter);
                },
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildBackgroundSwatch(ReaderBackgroundColor bg, KomaColors colors) {
    final selected = _bgColor == bg;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? colors.primary : _cardBorder,
          width: selected ? 1.5 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _bgColor = bg);
          widget.onBackgroundColorChanged(bg);
        },
        child: Container(
          constraints: const BoxConstraints(minWidth: 78, minHeight: 72),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: bg.color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: bg == ReaderBackgroundColor.white
                        ? Colors.black.withValues(alpha: 0.22)
                        : Colors.white.withValues(alpha: 0.25),
                    width: 1.0,
                  ),
                ),
                child: selected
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
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? colors.primary : colors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavigationTab(KomaColors colors) {
    final effectiveLayout =
        _tapPaging ? _tapZoneLayout : ReaderTapZoneLayout.disabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSectionHeader(
          'TAP ZONE LAYOUT',
          colors,
          trailing: widget.onPreviewTapZones == null
              ? null
              : InkWell(
                  key: const ValueKey('reader_tap_zone_preview_btn'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    widget.onPreviewTapZones?.call();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.grid_view_rounded,
                          size: 14,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'Preview',
                          style: context.komaText.meta.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final layout in ReaderTapZoneLayout.values)
              _buildChoiceChip(
                key: ValueKey('reader_tap_zone_${layout.name}'),
                label: layout.label,
                selected: effectiveLayout == layout,
                colors: colors,
                onTap: () {
                  HapticFeedback.selectionClick();
                  final enableTapPaging =
                      layout != ReaderTapZoneLayout.disabled;
                  final pagingChanged = _tapPaging != enableTapPaging;
                  setState(() {
                    _tapZoneLayout = layout;
                    _tapPaging = enableTapPaging;
                  });
                  if (pagingChanged) {
                    widget.onTapPagingChanged(enableTapPaging);
                  }
                  widget.onTapZoneLayoutChanged?.call(layout);
                  widget.onPreviewTapZones?.call();
                },
              ),
          ],
        ),
        if (effectiveLayout != ReaderTapZoneLayout.disabled) ...[
          const SizedBox(height: 14),
          _buildCard(
            colors,
            child: _buildSwitchTile(
              title: 'Invert tap zones',
              subtitle: 'Flips previous and next tap zones',
              value: _invertTaps,
              colors: colors,
              onChanged: (v) {
                setState(() => _invertTaps = v);
                widget.onInvertTapsChanged(v);
                widget.onPreviewTapZones?.call();
              },
            ),
          ),
        ],
        const SizedBox(height: 20),
        _buildSectionHeader('HARDWARE BUTTONS', colors),
        _buildCard(
          colors,
          child: Column(
            children: [
              _buildSwitchTile(
                title: 'Volume keys turn pages',
                subtitle: 'Volume down advances pages or scrolls.',
                value: _volumePaging,
                colors: colors,
                onChanged: (v) {
                  setState(() => _volumePaging = v);
                  widget.onVolumePagingChanged(v);
                },
              ),
              if (_volumePaging) ...[
                _buildDivider(),
                _buildSwitchTile(
                  title: 'Invert volume keys',
                  subtitle: 'Flips volume up/down turning direction',
                  value: _invertVolume,
                  colors: colors,
                  onChanged: (v) {
                    setState(() => _invertVolume = v);
                    widget.onInvertVolumeChanged(v);
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        _buildSectionHeader('PAGE & CHAPTER TRANSITIONS', colors),
        _buildCard(
          colors,
          child: Column(
            children: [
              _buildSwitchTile(
                key: const ValueKey('reader_page_transitions_switch'),
                title: 'Animate page transitions',
                subtitle: 'Smooth Mihon glide on tap and volume page turns',
                value: _pageTransitions,
                colors: colors,
                onChanged: (v) {
                  setState(() => _pageTransitions = v);
                  widget.onPageTransitionsChanged?.call(v);
                },
              ),
              _buildDivider(),
              _buildSwitchTile(
                key: const ValueKey('reader_chapter_transition_switch'),
                title: 'Show chapter transition',
                subtitle: 'Show summary page between consecutive chapters',
                value: _alwaysShowChapterTransition,
                colors: colors,
                onChanged: (v) {
                  setState(() => _alwaysShowChapterTransition = v);
                  widget.onAlwaysShowChapterTransitionChanged?.call(v);
                },
              ),
              _buildDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Page turn feel',
                      style: KomaText.body.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final feel in ReaderPageTurnFeel.values)
                          _buildChoiceChip(
                            key: ValueKey('reader_page_turn_feel_${feel.name}'),
                            label: feel.label,
                            selected: _pageTurnFeel == feel,
                            colors: colors,
                            onTap: () {
                              setState(() => _pageTurnFeel = feel);
                              widget.onPageTurnFeelChanged?.call(feel);
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Double-tap zoom speed',
                      style: KomaText.body.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final speed in ReaderDoubleTapZoomSpeed.values)
                          _buildChoiceChip(
                            key: ValueKey('reader_zoom_speed_${speed.name}'),
                            label: speed.label,
                            selected: _doubleTapZoomSpeed == speed,
                            colors: colors,
                            onTap: () {
                              setState(() => _doubleTapZoomSpeed = speed);
                              widget.onDoubleTapZoomSpeedChanged?.call(speed);
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              _buildDivider(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: _buildSliderRow(
                  sliderKey: const ValueKey('reader_controls_tap_sensitivity_slider'),
                  icon: Icons.touch_app_outlined,
                  label: 'Bar tap sensitivity',
                  subtitle: 'Center area & strictness to show top and bottom bars',
                  value: _controlsTapSensitivity,
                  min: kMinControlsTapSensitivity,
                  max: kMaxControlsTapSensitivity,
                  divisions: 8,
                  valueLabel: '${(_controlsTapSensitivity * 100).round()}%',
                  colors: colors,
                  onChanged: (v) {
                    setState(() => _controlsTapSensitivity = v);
                    widget.onControlsTapSensitivityChanged?.call(v);
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _buildSectionHeader('OFFLINE READING', colors),
        _buildCard(
          colors,
          child: Column(
            children: [
              _buildSwitchTile(
                key: const ValueKey('reader_auto_download_next_switch'),
                title: 'Auto-download next chapter',
                subtitle: 'Saves the next chapter locally while you read',
                value: _autoDownloadNext,
                colors: colors,
                onChanged: (v) {
                  setState(() => _autoDownloadNext = v);
                  widget.onAutoDownloadNextChanged?.call(v);
                },
              ),
              if (_autoDownloadNext) ...[
                _buildDivider(),
                _buildSwitchTile(
                  key: const ValueKey('reader_auto_download_wifi_switch'),
                  title: 'Wi-Fi only',
                  subtitle: 'Pause auto-downloads on mobile data',
                  value: _autoDownloadWifiOnly,
                  colors: colors,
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
    Key? sliderKey,
    required IconData icon,
    required String label,
    String? subtitle,
    required double value,
    required double min,
    required double max,
    int? divisions,
    required String valueLabel,
    required KomaColors colors,
    required ValueChanged<double> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: colors.textMuted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.komaText.bodySmallStrong.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                valueLabel,
                textAlign: TextAlign.end,
                maxLines: 1,
                softWrap: false,
                style: context.komaText.label.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.textMuted,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Padding(
              padding: const EdgeInsets.only(left: 28),
              child: Text(
                subtitle,
                style: context.komaText.label.copyWith(
                  color: colors.textMuted,
                  fontSize: 11.5,
                ),
              ),
            ),
          ],
          Slider(
            key: sliderKey,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// Helper function to display [ReaderSettingsSheet] in a modal bottom sheet.
Future<void> showReaderSettingsSheet({
  required BuildContext context,
  required ReaderMode currentMode,
  required bool hasModeOverride,
  ReaderMode? defaultMode,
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
  bool pageTransitions = true,
  bool alwaysShowChapterTransition = true,
  double controlsTapSensitivity = kDefaultControlsTapSensitivity,
  ReaderDoubleTapZoomSpeed doubleTapZoomSpeed = ReaderDoubleTapZoomSpeed.fast,
  ReaderPageTurnFeel pageTurnFeel = ReaderPageTurnFeel.smooth,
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
  VoidCallback? onPreviewTapZones,
  ValueChanged<ReaderColorFilter>? onColorFilterChanged,
  ValueChanged<bool>? onPageTransitionsChanged,
  ValueChanged<bool>? onAlwaysShowChapterTransitionChanged,
  ValueChanged<double>? onControlsTapSensitivityChanged,
  ValueChanged<ReaderDoubleTapZoomSpeed>? onDoubleTapZoomSpeedChanged,
  ValueChanged<ReaderPageTurnFeel>? onPageTurnFeelChanged,
}) {
  return showKomaSheetModal<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.22),
    builder: (sheetContext) => ReaderSettingsSheet(
      currentMode: currentMode,
      hasModeOverride: hasModeOverride,
      defaultMode: defaultMode,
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
      pageTransitions: pageTransitions,
      alwaysShowChapterTransition: alwaysShowChapterTransition,
      controlsTapSensitivity: controlsTapSensitivity,
      doubleTapZoomSpeed: doubleTapZoomSpeed,
      pageTurnFeel: pageTurnFeel,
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
      onPreviewTapZones: onPreviewTapZones,
      onColorFilterChanged: onColorFilterChanged,
      onPageTransitionsChanged: onPageTransitionsChanged,
      onAlwaysShowChapterTransitionChanged:
          onAlwaysShowChapterTransitionChanged,
      onControlsTapSensitivityChanged: onControlsTapSensitivityChanged,
      onDoubleTapZoomSpeedChanged: onDoubleTapZoomSpeedChanged,
      onPageTurnFeelChanged: onPageTurnFeelChanged,
    ),
  );
}
