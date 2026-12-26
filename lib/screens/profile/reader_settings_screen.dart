import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/reader_background_color.dart';
import '../../models/reader_double_tap_zoom_speed.dart';
import '../../models/reader_mode.dart';
import '../../models/reader_page_turn_feel.dart';
import '../../models/reader_scale_type.dart';
import '../../models/reader_spread_mode.dart';
import '../../models/reader_tap_zone_layout.dart';
import '../../services/reader_prefs_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/koma_motion_widgets.dart';
import '../../widgets/koma_snackbar.dart';
import '../../widgets/reader_mode_icon.dart';

/// Dedicated full-screen Reader Settings page accessible from Profile > Reading,
/// sharing the exact same persisted preferences as the in-reader settings sheet.
class ReaderSettingsScreen extends StatefulWidget {
  const ReaderSettingsScreen({
    super.key,
    this.readerPrefsStore,
  });

  final ReaderPrefsStore? readerPrefsStore;

  @override
  State<ReaderSettingsScreen> createState() => _ReaderSettingsScreenState();
}

class _ReaderSettingsScreenState extends State<ReaderSettingsScreen> {
  static const _modePrefKey = 'reader_mode';

  late final ReaderPrefsStore _store =
      widget.readerPrefsStore ?? ReaderPrefsStore();

  bool _loaded = false;
  ReaderMode _defaultMode = ReaderMode.ltr;
  int _seriesOverrideCount = 0;
  ReaderScaleType _scaleType = ReaderScaleType.fitScreen;
  ReaderBackgroundColor _bgColor = ReaderBackgroundColor.black;
  double _dim = 0.0;
  double _warmth = 0.0;
  bool _showPageNumber = true;
  bool _showBattery = false;
  bool _showClock = false;
  bool _tapPaging = false;
  bool _invertTaps = false;
  bool _volumePaging = false;
  bool _invertVolume = false;
  double _doubleTapZoom = 2.0;
  ReaderDoubleTapZoomSpeed _doubleTapZoomSpeed = ReaderDoubleTapZoomSpeed.fast;
  double _controlsTapSensitivity = kDefaultControlsTapSensitivity;
  double _verticalPageGap = 0.0;
  bool _cropBorders = false;
  ReaderSpreadMode _spreadMode = ReaderSpreadMode.smartPan;
  bool _autoDownloadNext = false;
  bool _autoDownloadWifiOnly = true;
  bool _preloadNextWifiOnly = false;
  int _prefetchAhead = ReaderPrefsStore.defaultPrefetchAhead;
  bool _pageTransitions = true;
  ReaderPageTurnFeel _pageTurnFeel = ReaderPageTurnFeel.smooth;
  bool _alwaysShowChapterTransition = true;
  ReaderOrientationLock _orientationLock = ReaderOrientationLock.free;
  bool _keepScreenOn = true;
  bool _displayCutout = true;
  double _autoScrollSpeed = ReaderPrefsStore.defaultAutoScrollSpeed;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    await _store.load();
    final storedMode = prefs.getString(_modePrefKey);
    var resolvedMode = ReaderMode.ltr;
    if (storedMode != null) {
      for (final m in ReaderMode.values) {
        if (m.name == storedMode) {
          resolvedMode = m;
          break;
        }
      }
    }
    if (!mounted) return;
    setState(() {
      _defaultMode = resolvedMode;
      _seriesOverrideCount = _store.allOverrides().length;
      _scaleType = _store.scaleType;
      _bgColor = _store.backgroundColor;
      _showPageNumber = _store.showPageNumber;
      _showBattery = _store.showBattery;
      _showClock = _store.showClock;
      _invertTaps = _store.invertTaps;
      _invertVolume = _store.invertVolume;
      _cropBorders = _store.cropBorders;
      _spreadMode = _store.spreadMode;
      _autoDownloadNext = _store.autoDownloadNext;
      _autoDownloadWifiOnly = _store.autoDownloadWifiOnly;
      _preloadNextWifiOnly = _store.preloadNextWifiOnly;
      _prefetchAhead = _store.prefetchAhead;
      _pageTransitions = _store.pageTransitions;
      _pageTurnFeel = _store.pageTurnFeel;
      _alwaysShowChapterTransition = _store.alwaysShowChapterTransition;
      _orientationLock = _store.orientationLock;
      _keepScreenOn = _store.keepScreenOn;
      _displayCutout = _store.displayCutout;
      _autoScrollSpeed = _store.autoScrollSpeed;
      _doubleTapZoomSpeed = _store.doubleTapZoomSpeed;
      _controlsTapSensitivity = _store.controlsTapSensitivity;
      _dim = _store.dim;
      _warmth = _store.warmth;
      _volumePaging = _store.volumePaging;
      _tapPaging = _store.tapPaging;
      _doubleTapZoom = _store.doubleTapZoom;
      _verticalPageGap = _store.verticalPageGap;
      _loaded = true;
    });
  }

  Future<void> _setDefaultMode(ReaderMode mode) async {
    setState(() => _defaultMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_modePrefKey, mode.name);
  }

  Future<void> _clearAllOverrides() async {
    await _store.clearAll();
    if (!mounted) return;
    setState(() => _seriesOverrideCount = 0);
    showKomaSnackbar(context, message: 'Reset all per-series reading modes');
  }

  String _formatZoom(double value) {
    final formatted = value.toStringAsFixed(2);
    return formatted.endsWith('0') ? value.toStringAsFixed(1) : formatted;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    return Scaffold(
      backgroundColor: colors.background,
      body: KomaFrostedPageLayout(
        topBar: const AppTopBar(
          title: 'Reader settings',
          plainBack: true,
          showDownloads: false,
        ),
        bodyBuilder: (context, topInset) => KomaFadeThroughSwitcher(
          child: !_loaded
              ? Padding(
                  key: const ValueKey('reader_settings_loading'),
                  padding: EdgeInsets.only(top: topInset),
                  child: Center(
                    child: KomaCircularProgressIndicator(
                      size: 28,
                      strokeWidth: 2.8,
                      wavy: false,
                      color: colors.primary,
                    ),
                  ),
                )
              : ListView(
                  key: const ValueKey('reader_settings_content'),
                  clipBehavior: Clip.none,
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    topInset + 8,
                    16,
                    MediaQuery.paddingOf(context).bottom + 36,
                  ),
                  children: [
                        _SectionLabel('DEFAULT READING MODE'),
                        const SizedBox(height: 8),
                        KomaGlassCard(
                          padding: EdgeInsets.zero,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (int i = 0; i < ReaderMode.values.length; i++) ...[
                                if (i > 0) const _RowDivider(),
                                _ModeRow(
                                  mode: ReaderMode.values[i],
                                  selected: ReaderMode.values[i] == _defaultMode,
                                  onTap: () =>
                                      _setDefaultMode(ReaderMode.values[i]),
                                ),
                              ],
                              if (_seriesOverrideCount > 0) ...[
                                const _RowDivider(),
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 2,
                                  ),
                                  leading: Icon(
                                    Icons.restart_alt_rounded,
                                    size: 21,
                                    color: colors.textMuted,
                                  ),
                                  title: Text(
                                    'Reset $_seriesOverrideCount series override${_seriesOverrideCount == 1 ? '' : 's'}',
                                    style: context.komaText.bodyStrong,
                                  ),
                                  subtitle: Text(
                                    'Make all series follow the default mode',
                                    style: context.komaText.bodySmall,
                                  ),
                                  onTap: _clearAllOverrides,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),

                        _SectionLabel('LAYOUT & SCALING'),
                        const SizedBox(height: 8),
                        KomaGlassCard(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Page fit / scale',
                                style: context.komaText.bodyStrong,
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final scale in ReaderScaleType.values)
                                    KomaGlassPill(
                                      label: scale.label,
                                      compact: true,
                                      selected: _scaleType == scale,
                                      onTap: () {
                                        setState(() => _scaleType = scale);
                                        _store.setScaleType(scale);
                                      },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'Double-page spreads',
                                style: context.komaText.bodyStrong,
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final spread in ReaderSpreadMode.values)
                                    KomaGlassPill(
                                      label: spread.label,
                                      compact: true,
                                      selected: _spreadMode == spread,
                                      onTap: () {
                                        setState(() => _spreadMode = spread);
                                        _store.setSpreadMode(spread);
                                      },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              Divider(
                                height: 1,
                                color: context.komaHairline(
                                  const Color(0x12FFFFFF),
                                ),
                              ),
                              const SizedBox(height: 8),
                              _SliderRow(
                                icon: Icons.zoom_in_rounded,
                                label: 'Zoom',
                                valueText: '${_formatZoom(_doubleTapZoom)}×',
                                slider: Slider(
                                  value: _doubleTapZoom,
                                  min: 1.25,
                                  max: 3.0,
                                  divisions: 7,
                                  onChanged: (v) {
                                    final snapped = (v * 4).round() / 4;
                                    setState(() => _doubleTapZoom = snapped);
                                    _store.setDoubleTapZoom(snapped);
                                  },
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                'Double-tap animation',
                                style: context.komaText.bodyStrong,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Controls how smoothly double-tap zoom animates',
                                style: context.komaText.bodySmall.copyWith(
                                  color: colors.textMuted,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final speed
                                      in ReaderDoubleTapZoomSpeed.values)
                                    KomaGlassPill(
                                      key: ValueKey(
                                        'reader_double_tap_speed_${speed.name}',
                                      ),
                                      label: speed.label,
                                      compact: true,
                                      selected: _doubleTapZoomSpeed == speed,
                                      onTap: () {
                                        setState(
                                          () => _doubleTapZoomSpeed = speed,
                                        );
                                        _store.setDoubleTapZoomSpeed(speed);
                                      },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              _SliderRow(
                                icon: Icons.view_day_outlined,
                                label: 'Gap',
                                valueText: _verticalPageGap <= 0
                                    ? 'None'
                                    : '${_verticalPageGap.round()}px',
                                slider: Slider(
                                  value: _verticalPageGap,
                                  min: 0.0,
                                  max: 32.0,
                                  divisions: 8,
                                  onChanged: (v) {
                                    final snapped = (v / 4).round() * 4.0;
                                    setState(() => _verticalPageGap = snapped);
                                    _store.setVerticalPageGap(snapped);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        KomaGlassCard(
                          padding: EdgeInsets.zero,
                          child: SwitchListTile.adaptive(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 4,
                            ),
                            secondary: Icon(
                              Icons.crop_rounded,
                              size: 20,
                              color: colors.textMuted,
                            ),
                            title: Text(
                              'Crop page borders',
                              style: context.komaText.bodyStrong,
                            ),
                            subtitle: Text(
                              'Trim uniform white or black scan margins',
                              style: context.komaText.bodySmall,
                            ),
                            value: _cropBorders,
                            onChanged: (v) {
                              setState(() => _cropBorders = v);
                              _store.setCropBorders(v);
                            },
                          ),
                        ),
                        const SizedBox(height: 22),

                        _SectionLabel('DISPLAY & COMFORT'),
                        const SizedBox(height: 8),
                        KomaGlassCard(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Canvas background',
                                style: context.komaText.bodyStrong,
                              ),
                              const SizedBox(height: 12),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    for (final bg in ReaderBackgroundColor.values)
                                      Padding(
                                        padding: const EdgeInsets.only(right: 10),
                                        child: _BackgroundSwatchTile(
                                          bg: bg,
                                          selected: _bgColor == bg,
                                          onTap: () {
                                            setState(() => _bgColor = bg);
                                            _store.setBackgroundColor(bg);
                                          },
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                              Divider(
                                height: 1,
                                color: context.komaHairline(
                                  const Color(0x12FFFFFF),
                                ),
                              ),
                              const SizedBox(height: 8),
                              _SliderRow(
                                icon: Icons.dark_mode_outlined,
                                label: 'Dim',
                                valueText: '${(_dim * 100).round()}%',
                                slider: Slider(
                                  value: _dim,
                                  onChanged: (v) {
                                    setState(() => _dim = v);
                                    _store.setDim(v);
                                  },
                                ),
                              ),
                              _SliderRow(
                                icon: Icons.wb_incandescent_outlined,
                                label: 'Warmth',
                                valueText: '${(_warmth * 100).round()}%',
                                slider: Slider(
                                  value: _warmth,
                                  onChanged: (v) {
                                    setState(() => _warmth = v);
                                    _store.setWarmth(v);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        KomaGlassCard(
                          padding: EdgeInsets.zero,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _ToggleRow(
                                title: 'Page numbers',
                                subtitle: 'Show current page indicator in HUD',
                                value: _showPageNumber,
                                onChanged: (v) {
                                  setState(() => _showPageNumber = v);
                                  _store.setShowPageNumber(v);
                                },
                              ),
                              const _RowDivider(),
                              _ToggleRow(
                                title: 'Battery status',
                                subtitle: 'Show device battery percentage in HUD',
                                value: _showBattery,
                                onChanged: (v) {
                                  setState(() => _showBattery = v);
                                  _store.setShowBattery(v);
                                },
                              ),
                              const _RowDivider(),
                              _ToggleRow(
                                title: 'Current time',
                                subtitle: 'Show live clock in HUD',
                                value: _showClock,
                                onChanged: (v) {
                                  setState(() => _showClock = v);
                                  _store.setShowClock(v);
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),

                        _SectionLabel('NAVIGATION & CONTROLS'),
                        const SizedBox(height: 8),
                        KomaGlassCard(
                          padding: EdgeInsets.zero,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _ToggleRow(
                                title: 'Tap edges to turn pages',
                                subtitle:
                                    'Paged modes only. Center toggles controls.',
                                value: _tapPaging,
                                onChanged: (v) {
                                  setState(() => _tapPaging = v);
                                  _store.setTapPaging(v);
                                },
                              ),
                              const _RowDivider(),
                              _ToggleRow(
                                title: 'Invert tap zones',
                                subtitle: 'Flips left and right advance edges',
                                value: _invertTaps,
                                onChanged: (v) {
                                  setState(() => _invertTaps = v);
                                  _store.setInvertTaps(v);
                                },
                              ),
                              const _RowDivider(),
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(18, 12, 18, 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Bar tap sensitivity',
                                      style: context.komaText.bodyStrong,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'How centered and strict a tap must be to reveal the top and bottom reader bars',
                                      style: context.komaText.bodySmall.copyWith(
                                        color: colors.textMuted,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    _SliderRow(
                                      icon: Icons.touch_app_rounded,
                                      label: 'Area',
                                      valueText:
                                          '${(_controlsTapSensitivity * 100).round()}%',
                                      slider: Slider(
                                        key: const ValueKey(
                                          'reader_controls_tap_sensitivity_slider',
                                        ),
                                        value: _controlsTapSensitivity,
                                        min: kMinControlsTapSensitivity,
                                        max: kMaxControlsTapSensitivity,
                                        divisions: 8,
                                        onChanged: (v) {
                                          final snapped =
                                              (v * 10).round() / 10.0;
                                          setState(
                                            () => _controlsTapSensitivity =
                                                snapped,
                                          );
                                          _store.setControlsTapSensitivity(
                                            snapped,
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const _RowDivider(),
                              _ToggleRow(
                                title: 'Volume keys turn pages',
                                subtitle:
                                    'Volume down advances pages or scrolls',
                                value: _volumePaging,
                                onChanged: (v) {
                                  setState(() => _volumePaging = v);
                                  _store.setVolumePaging(v);
                                },
                              ),
                              const _RowDivider(),
                              _ToggleRow(
                                title: 'Invert volume keys',
                                subtitle:
                                    'Flips volume up/down turning direction',
                                value: _invertVolume,
                                onChanged: (v) {
                                  setState(() => _invertVolume = v);
                                  _store.setInvertVolume(v);
                                },
                              ),
                              const _RowDivider(),
                              _ToggleRow(
                                key: const ValueKey(
                                  'profile_reader_page_transitions_switch',
                                ),
                                title: 'Animate page transitions',
                                subtitle:
                                    'Animate page turns on tap and volume keys',
                                value: _pageTransitions,
                                onChanged: (v) {
                                  setState(() => _pageTransitions = v);
                                  _store.setPageTransitions(v);
                                },
                              ),
                              const _RowDivider(),
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(18, 12, 18, 14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Page snap feel',
                                      style: context.komaText.bodyStrong,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _pageTurnFeel.description,
                                      style: context.komaText.bodySmall.copyWith(
                                        color: colors.textMuted,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final feel
                                            in ReaderPageTurnFeel.values)
                                          KomaGlassPill(
                                            key: ValueKey(
                                              'profile_reader_page_turn_feel_${feel.name}',
                                            ),
                                            label: feel.label,
                                            compact: true,
                                            selected: _pageTurnFeel == feel,
                                            onTap: () {
                                              setState(
                                                () => _pageTurnFeel = feel,
                                              );
                                              _store.setPageTurnFeel(feel);
                                            },
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const _RowDivider(),
                              _ToggleRow(
                                key: const ValueKey(
                                  'profile_reader_chapter_transition_switch',
                                ),
                                title: 'Show chapter transition',
                                subtitle:
                                    'Show summary page between consecutive chapters',
                                value: _alwaysShowChapterTransition,
                                onChanged: (v) {
                                  setState(
                                    () => _alwaysShowChapterTransition = v,
                                  );
                                  _store.setAlwaysShowChapterTransition(v);
                                },
                              ),
                              const _RowDivider(),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Orientation lock',
                                      style: context.komaText.bodyStrong,
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final lock
                                            in ReaderOrientationLock.values)
                                          KomaGlassPill(
                                            key: ValueKey(
                                              'reader_orientation_${lock.name}',
                                            ),
                                            label: lock.label,
                                            compact: true,
                                            selected: _orientationLock == lock,
                                            onTap: () {
                                              setState(
                                                () => _orientationLock = lock,
                                              );
                                              _store.setOrientationLock(lock);
                                            },
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const _RowDivider(),
                              _ToggleRow(
                                key: const ValueKey(
                                  'profile_reader_keep_screen_on_switch',
                                ),
                                title: 'Keep screen on',
                                subtitle: 'Prevent screen timeout while reading',
                                value: _keepScreenOn,
                                onChanged: (v) {
                                  setState(() => _keepScreenOn = v);
                                  _store.setKeepScreenOn(v);
                                },
                              ),
                              const _RowDivider(),
                              _ToggleRow(
                                key: const ValueKey(
                                  'profile_reader_display_cutout_switch',
                                ),
                                title: 'Draw into display cutout',
                                subtitle: 'Extend pages behind camera notch',
                                value: _displayCutout,
                                onChanged: (v) {
                                  setState(() => _displayCutout = v);
                                  _store.setDisplayCutout(v);
                                },
                              ),
                              const _RowDivider(),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
                                child: _SliderRow(
                                  icon: Icons.slow_motion_video_rounded,
                                  label: 'Auto-scroll',
                                  valueText: '${_autoScrollSpeed.toStringAsFixed(1)}×',
                                  slider: Slider(
                                    key: const ValueKey(
                                      'reader_auto_scroll_speed_slider',
                                    ),
                                    value: _autoScrollSpeed,
                                    min: ReaderPrefsStore.minAutoScrollSpeed,
                                    max: ReaderPrefsStore.maxAutoScrollSpeed,
                                    divisions: 9,
                                    onChanged: (v) {
                                      setState(() => _autoScrollSpeed = v);
                                      _store.setAutoScrollSpeed(v);
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),

                        _SectionLabel('OFFLINE READING'),
                        const SizedBox(height: 8),
                        KomaGlassCard(
                          padding: EdgeInsets.zero,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _ToggleRow(
                                title: 'Auto-download next chapter',
                                subtitle:
                                    'Saves the next chapter locally while you read',
                                value: _autoDownloadNext,
                                onChanged: (v) {
                                  setState(() => _autoDownloadNext = v);
                                  _store.setAutoDownloadNext(v);
                                },
                              ),
                              if (_autoDownloadNext) ...[
                                const _RowDivider(),
                                _ToggleRow(
                                  title: 'Wi-Fi only',
                                  subtitle:
                                      'Pause auto-downloads on mobile data',
                                  value: _autoDownloadWifiOnly,
                                  onChanged: (v) {
                                    setState(() => _autoDownloadWifiOnly = v);
                                    _store.setAutoDownloadWifiOnly(v);
                                  },
                                ),
                              ],
                              const _RowDivider(),
                              _ToggleRow(
                                title: 'Preload next chapter on Wi-Fi only',
                                subtitle:
                                    'Skip background prebuffering on mobile data',
                                value: _preloadNextWifiOnly,
                                onChanged: (v) {
                                  setState(() => _preloadNextWifiOnly = v);
                                  _store.setPreloadNextWifiOnly(v);
                                },
                              ),
                              const _RowDivider(),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            'Prefetch pages ahead',
                                            style: context.komaText.bodyStrong,
                                          ),
                                        ),
                                        Text(
                                          '$_prefetchAhead pages',
                                          style: context.komaText.bodySmall
                                              .copyWith(
                                            color: context.komaColors.primary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Warms upcoming pages in bounded disk cache',
                                      style: context.komaText.bodySmall,
                                    ),
                                    Slider(
                                      key: const ValueKey(
                                        'reader_prefetch_ahead_slider',
                                      ),
                                      min: ReaderPrefsStore.minPrefetchAhead
                                          .toDouble(),
                                      max: ReaderPrefsStore.maxPrefetchAhead
                                          .toDouble(),
                                      divisions:
                                          ReaderPrefsStore.maxPrefetchAhead -
                                              ReaderPrefsStore.minPrefetchAhead,
                                      value: _prefetchAhead.toDouble(),
                                      onChanged: (v) {
                                        final next = v.round();
                                        setState(() => _prefetchAhead = next);
                                        _store.setPrefetchAhead(next);
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: context.komaText.eyebrow.copyWith(
          color: context.komaColors.textMuted,
        ),
      ),
    );
  }
}

class _ModeRow extends StatelessWidget {
  const _ModeRow({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final ReaderMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
      leading: ReaderModeIcon(
        mode: mode,
        size: 21,
        color: selected ? colors.primary : colors.textMuted,
      ),
      title: Text(
        mode.label,
        style: context.komaText.bodyStrong.copyWith(
          color: selected ? colors.primary : colors.textPrimary,
        ),
      ),
      trailing: selected
          ? Icon(Icons.check_rounded, size: 20, color: colors.primary)
          : null,
      onTap: onTap,
    );
  }
}

class _BackgroundSwatchTile extends StatelessWidget {
  const _BackgroundSwatchTile({
    required this.bg,
    required this.selected,
    required this.onTap,
  });

  final ReaderBackgroundColor bg;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Material(
      color: colors.surfaceHigh.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected
              ? colors.primary
              : context.komaHairline(const Color(0x18FFFFFF)),
          width: selected ? 1.5 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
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
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.icon,
    required this.label,
    required this.valueText,
    required this.slider,
  });

  final IconData icon;
  final String label;
  final String valueText;
  final Widget slider;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Row(
      children: [
        Icon(icon, size: 20, color: colors.textMuted),
        const SizedBox(width: 10),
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
        Expanded(child: slider),
        SizedBox(
          width: 44,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: context.komaText.label.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textMuted,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile.adaptive(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
      title: Text(title, style: context.komaText.bodyStrong),
      subtitle: Text(
        subtitle,
        style: context.komaText.bodySmall.copyWith(
          color: context.komaColors.textMuted,
        ),
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}

class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      color: context.komaHairline(const Color(0x12FFFFFF)),
      height: 1,
      indent: 18,
    );
  }
}
