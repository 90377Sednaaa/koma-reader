import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../theme/app_theme.dart';
import '../../../theme/cover_theme_service.dart';
import '../../../theme/koma_typography.dart';
import '../../../widgets/app_top_bar.dart';
import '../../../widgets/glass/koma_segmented_control.dart';

/// Formats a [Color] as an uppercase 6-digit hex string (`#7C4DFF`).
String formatHexColor(Color color) {
  final rgb = color.toARGB32() & 0x00FFFFFF;
  return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

/// Parses a `#RRGGBB` or `RRGGBB` hex string into an opaque [Color],
/// or returns `null` when invalid.
Color? parseHexColor(String raw) {
  final cleaned = raw.trim().replaceFirst('#', '');
  if (cleaned.length != 6) return null;
  final value = int.tryParse(cleaned, radix: 16);
  if (value == null) return null;
  return Color(0xFF000000 | value);
}

/// Curated editorial starting accents inside the custom color picker.
const List<Color> _kQuickSwatches = <Color>[
  Color(0xFF7C4DFF), // Electric Violet
  Color(0xFFE11D48), // Crimson
  Color(0xFFF97316), // Tangelo
  Color(0xFFEAB308), // Amber Gold
  Color(0xFF10B981), // Emerald
  Color(0xFF06B6D4), // Cyan
  Color(0xFF3B82F6), // Cobalt
  Color(0xFFA855F7), // Orchid
  Color(0xFFEC4899), // Rose
  Color(0xFF94A3B8), // Slate
];

/// Result returned by [showCustomColorPickerSheet] with per-role overrides
/// and surface-harmonization preferences.
@immutable
class CustomColorResult {
  const CustomColorResult({
    required this.primary,
    this.secondary,
    this.surface,
    this.background,
    this.tintSurfaces = false,
    this.paletteStyle = CoverPaletteStyle.tonalSpot,
  });

  final Color primary;
  final Color? secondary;
  final Color? surface;
  final Color? background;
  final bool tintSurfaces;
  final CoverPaletteStyle paletteStyle;
}

enum _ColorRole {
  accent('Accent'),
  secondary('Secondary'),
  surface('Surface'),
  canvas('Canvas');

  const _ColorRole(this.label);
  final String label;
}

const List<CoverPaletteStyle> _kHarmonyStyles = <CoverPaletteStyle>[
  CoverPaletteStyle.tonalSpot,
  CoverPaletteStyle.vibrant,
  CoverPaletteStyle.expressive,
  CoverPaletteStyle.fidelity,
  CoverPaletteStyle.monochrome,
];

/// Opens the dedicated full-screen Custom Theme page allowing the user to
/// customize primary accent, surface tinting, and optional advanced roles.
Future<CustomColorResult?> showCustomColorPickerSheet(
  BuildContext context, {
  required Color initialColor,
  Color? initialSecondary,
  Color? initialSurface,
  Color? initialBackground,
  bool initialTintSurfaces = false,
  CoverPaletteStyle initialPaletteStyle = CoverPaletteStyle.tonalSpot,
}) {
  return Navigator.of(context).push<CustomColorResult>(
    MaterialPageRoute<CustomColorResult>(
      builder: (_) => CustomThemeScreen(
        initialColor: initialColor,
        initialSecondary: initialSecondary,
        initialSurface: initialSurface,
        initialBackground: initialBackground,
        initialTintSurfaces: initialTintSurfaces,
        initialPaletteStyle: initialPaletteStyle,
      ),
    ),
  );
}

class CustomThemeScreen extends StatefulWidget {
  const CustomThemeScreen({
    super.key,
    required this.initialColor,
    this.initialSecondary,
    this.initialSurface,
    this.initialBackground,
    required this.initialTintSurfaces,
    required this.initialPaletteStyle,
  });

  final Color initialColor;
  final Color? initialSecondary;
  final Color? initialSurface;
  final Color? initialBackground;
  final bool initialTintSurfaces;
  final CoverPaletteStyle initialPaletteStyle;

  @override
  State<CustomThemeScreen> createState() => _CustomThemeScreenState();
}

class _CustomThemeScreenState extends State<CustomThemeScreen> {
  _ColorRole _role = _ColorRole.accent;
  late Color _primary;
  Color? _secondary;
  Color? _surface;
  Color? _background;
  late bool _tintSurfaces;
  late CoverPaletteStyle _paletteStyle;
  bool _advancedOpen = false;

  late HSVColor _hsv;
  late final TextEditingController _hexController;
  String? _hexError;

  @override
  void initState() {
    super.initState();
    _primary = widget.initialColor.withValues(alpha: 1.0);
    _secondary = widget.initialSecondary?.withValues(alpha: 1.0);
    _surface = widget.initialSurface?.withValues(alpha: 1.0);
    _background = widget.initialBackground?.withValues(alpha: 1.0);
    _tintSurfaces = widget.initialTintSurfaces;
    _paletteStyle = widget.initialPaletteStyle;
    _advancedOpen =
        _secondary != null || _surface != null || _background != null;
    _hsv = HSVColor.fromColor(_primary);
    _hexController = TextEditingController(text: formatHexColor(_primary));
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  KomaColors _previewPalette(Brightness brightness) {
    return AppTheme.resolvePalette(
      preset: AppThemePreset.custom,
      brightness: brightness,
      customPrimary: _primary,
      customSecondary: _secondary,
      customSurface: _surface,
      customBackground: _background,
      tintSurfaces: _tintSurfaces,
      paletteStyle: _paletteStyle,
    );
  }

  Color _effectiveColorForRole(_ColorRole role, Brightness brightness) {
    final p = _previewPalette(brightness);
    return switch (role) {
      _ColorRole.accent => _primary,
      _ColorRole.secondary => _secondary ?? p.secondary,
      _ColorRole.surface => _surface ?? p.surface,
      _ColorRole.canvas => _background ?? p.background,
    };
  }

  bool _isRoleCustom(_ColorRole role) => switch (role) {
        _ColorRole.accent => true,
        _ColorRole.secondary => _secondary != null,
        _ColorRole.surface => _surface != null,
        _ColorRole.canvas => _background != null,
      };

  void _syncHexField(Color color) {
    final hex = formatHexColor(color);
    _hexController.value = TextEditingValue(
      text: hex,
      selection: TextSelection.collapsed(offset: hex.length),
    );
  }

  void _selectRole(_ColorRole role, Brightness brightness) {
    if (_role == role) return;
    final nextColor = _effectiveColorForRole(role, brightness);
    setState(() {
      _role = role;
      _hsv = HSVColor.fromColor(nextColor);
      _hexError = null;
    });
    _syncHexField(nextColor);
  }

  void _applyColorToActiveRole(Color color) {
    final opaque = color.withValues(alpha: 1.0);
    switch (_role) {
      case _ColorRole.accent:
        _primary = opaque;
      case _ColorRole.secondary:
        _secondary = opaque;
      case _ColorRole.surface:
        _surface = opaque;
      case _ColorRole.canvas:
        _background = opaque;
    }
  }

  void _resetActiveRole(Brightness brightness) {
    setState(() {
      switch (_role) {
        case _ColorRole.accent:
          return;
        case _ColorRole.secondary:
          _secondary = null;
        case _ColorRole.surface:
          _surface = null;
        case _ColorRole.canvas:
          _background = null;
      }
      final nextColor = _effectiveColorForRole(_role, brightness);
      _hsv = HSVColor.fromColor(nextColor);
      _hexError = null;
      _syncHexField(nextColor);
    });
  }

  void _selectHarmony(CoverPaletteStyle style, Brightness brightness) {
    if (_paletteStyle == style) return;
    HapticFeedback.selectionClick();
    setState(() {
      _paletteStyle = style;
      if (_role == _ColorRole.secondary && _secondary == null) {
        final nextColor = _effectiveColorForRole(_role, brightness);
        _hsv = HSVColor.fromColor(nextColor);
        _hexError = null;
        _syncHexField(nextColor);
      }
    });
  }

  void _updateHsv(HSVColor next, {bool syncHex = true}) {
    final nextColor = next.toColor();
    setState(() {
      _hsv = next;
      _applyColorToActiveRole(nextColor);
      _hexError = null;
    });
    if (syncHex) {
      _syncHexField(nextColor);
    }
  }

  void _onHexChanged(String value) {
    final parsed = parseHexColor(value);
    if (parsed == null) {
      setState(() => _hexError = 'Enter a 6-digit hex code (e.g. #7C4DFF)');
      return;
    }
    _updateHsv(HSVColor.fromColor(parsed), syncHex: false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final brightness = Theme.of(context).brightness;
    final preview = _previewPalette(brightness);
    final picked = _hsv.toColor();
    final onPicked = preview.onPrimary;
    final isRoleCustom = _isRoleCustom(_role);

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          children: [
            const AppTopBar(title: 'Custom theme', plainBack: true),
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
            // Live multi-element UI preview strip
            RepaintBoundary(
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: preview.background,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: context.komaHairline(const Color(0x1EFFFFFF)),
                  ),
                ),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: preview.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: context.komaHairline(const Color(0x14FFFFFF)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: picked,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: context.komaHairline(
                              Colors.white.withValues(alpha: 0.25),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              formatHexColor(picked),
                              style: context.komaText.bodyStrong.copyWith(
                                color: preview.textPrimary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            Text(
                              'Live accent preview',
                              style: context.komaText.meta.copyWith(
                                color: preview.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: preview.secondary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'New',
                          style: context.komaText.badge.copyWith(
                            color: preview.onSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: preview.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Read',
                          style: context.komaText.label.copyWith(
                            color: preview.onPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),

            // 1-tap curated swatches right up front
            SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _kQuickSwatches.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final swatch = _kQuickSwatches[index];
                  final selected = swatch.toARGB32() == picked.toARGB32();
                  return GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _updateHsv(HSVColor.fromColor(swatch));
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: swatch,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected
                              ? colors.textPrimary
                              : context.komaHairline(
                                  Colors.white.withValues(alpha: 0.22),
                                ),
                          width: selected ? 2.5 : 1.0,
                        ),
                      ),
                      child: selected
                          ? Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: swatch.computeLuminance() > 0.5
                                  ? const Color(0xFF101216)
                                  : Colors.white,
                            )
                          : null,
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),

            // 2D Saturation × Value gradient canvas
            RepaintBoundary(
              child: _SaturationValuePad(
                hsv: _hsv,
                onChanged: (sat, val) => _updateHsv(
                  _hsv.withSaturation(sat).withValue(val),
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Full-spectrum Hue slider bar
            RepaintBoundary(
              child: _HueSliderBar(
                hue: _hsv.hue,
                onChanged: (hue) => _updateHsv(_hsv.withHue(hue)),
              ),
            ),
            const SizedBox(height: 14),

            // Bidirectional Hex input field
            TextField(
              key: const Key('custom_color_hex_field'),
              controller: _hexController,
              textCapitalization: TextCapitalization.characters,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
                LengthLimitingTextInputFormatter(7),
              ],
              style: context.komaText.bodyStrong.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                labelText: _advancedOpen
                    ? 'Hex color (${_role.label})'
                    : 'Hex color',
                hintText: '#7C4DFF',
                errorText: _hexError,
                prefixIcon: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: picked,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: context.komaHairline(
                          Colors.white.withValues(alpha: 0.24),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              onChanged: _onHexChanged,
            ),
            const SizedBox(height: 14),

            // Simple 1-tap surface tinting toggle
            Material(
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: context.komaHairline(const Color(0x16FFFFFF)),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                key: const Key('custom_color_tint_switch'),
                dense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
                title: Text(
                  'Tint cards & background',
                  style: context.komaText.bodyStrong,
                ),
                subtitle: Text(
                  'Automatically blend your color across the UI',
                  style: context.komaText.meta,
                ),
                value: _tintSurfaces,
                onChanged: (val) => setState(() => _tintSurfaces = val),
              ),
            ),
            const SizedBox(height: 12),

            // Collapsible Advanced Colors section (collapsed by default)
            Material(
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: context.komaHairline(const Color(0x16FFFFFF)),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    key: const Key('custom_color_advanced_toggle'),
                    dense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
                    title: Text(
                      'Advanced settings',
                      style: context.komaText.bodyStrong,
                    ),
                    subtitle: Text(
                      (_secondary != null ||
                              _surface != null ||
                              _background != null)
                          ? 'Custom overrides active'
                          : 'Optional: customize secondary, cards, or background',
                      style: context.komaText.meta,
                    ),
                    trailing: Icon(
                      _advancedOpen
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: colors.textMuted,
                    ),
                    onTap: () {
                      setState(() {
                        _advancedOpen = !_advancedOpen;
                        if (!_advancedOpen && _role != _ColorRole.accent) {
                          _role = _ColorRole.accent;
                          _hsv = HSVColor.fromColor(_primary);
                          _hexError = null;
                          _syncHexField(_primary);
                        }
                      });
                    },
                  ),
                  if (_advancedOpen) ...[
                    Divider(
                      height: 1,
                      color: context.komaHairline(const Color(0x14FFFFFF)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          KomaSegmentedControl<_ColorRole>(
                            key: const Key('custom_color_role_selector'),
                            value: _role,
                            height: 40,
                            showCheckmark: false,
                            onChanged: (role) => _selectRole(role, brightness),
                            segments: [
                              for (final role in _ColorRole.values)
                                KomaSegment(value: role, label: role.label),
                            ],
                          ),
                          if (_role != _ColorRole.accent) ...[
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    isRoleCustom
                                        ? '${_role.label}: custom override'
                                        : '${_role.label}: auto from accent',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: context.komaText.meta,
                                  ),
                                ),
                                if (isRoleCustom)
                                  TextButton(
                                    key: const Key(
                                        'custom_color_reset_role_button'),
                                    onPressed: () =>
                                        _resetActiveRole(brightness),
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(0, 32),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10),
                                    ),
                                    child: const Text('Reset to auto'),
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 12),
                          Text(
                            'Color harmony',
                            style: context.komaText.label
                                .copyWith(color: colors.textMuted),
                          ),
                          if (_secondary != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Secondary has a custom override — reset it to auto to apply harmony',
                              style: context.komaText.meta,
                            ),
                          ],
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final style in _kHarmonyStyles)
                                ChoiceChip(
                                  key: Key('custom_color_harmony_${style.name}'),
                                  label: Text(style.label),
                                  selected: _paletteStyle == style,
                                  showCheckmark: false,
                                  visualDensity: VisualDensity.compact,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  labelPadding: EdgeInsets.zero,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  backgroundColor: colors.surfaceHigh,
                                  selectedColor: preview.primary.withValues(
                                    alpha: brightness == Brightness.light
                                        ? 0.16
                                        : 0.24,
                                  ),
                                  side: BorderSide(
                                    color: _paletteStyle == style
                                        ? preview.primary.withValues(alpha: 0.72)
                                        : context.komaHairline(
                                            const Color(0x18FFFFFF),
                                          ),
                                  ),
                                  labelStyle: context.komaText.label.copyWith(
                                    color: colors.textPrimary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  onSelected: (_) =>
                                      _selectHarmony(style, brightness),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
              decoration: BoxDecoration(
                color: colors.background,
                border: Border(
                  top: BorderSide(
                    color: context.komaHairline(
                      Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.textPrimary,
                        side: BorderSide(
                          color: context.komaHairline(const Color(0x28FFFFFF)),
                        ),
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      key: const Key('custom_color_apply_button'),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        Navigator.of(context).pop(
                          CustomColorResult(
                            primary: _primary,
                            secondary: _secondary,
                            surface: _surface,
                            background: _background,
                            tintSurfaces: _tintSurfaces,
                            paletteStyle: _paletteStyle,
                          ),
                        );
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: _primary,
                        foregroundColor: onPicked,
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text('Apply'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SaturationValuePad extends StatelessWidget {
  const _SaturationValuePad({
    required this.hsv,
    required this.onChanged,
  });

  final HSVColor hsv;
  final void Function(double saturation, double value) onChanged;

  void _handlePoint(Offset localPosition, Size size) {
    final sat = (localPosition.dx / size.width).clamp(0.0, 1.0);
    final val = (1.0 - (localPosition.dy / size.height)).clamp(0.0, 1.0);
    onChanged(sat, val);
  }

  @override
  Widget build(BuildContext context) {
    final hueColor = HSVColor.fromAHSV(1.0, hsv.hue, 1.0, 1.0).toColor();

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, 168);
        final thumbX = (hsv.saturation * size.width).clamp(0.0, size.width);
        final thumbY = ((1.0 - hsv.value) * size.height).clamp(0.0, size.height);

        return GestureDetector(
          onPanDown: (details) => _handlePoint(details.localPosition, size),
          onPanUpdate: (details) => _handlePoint(details.localPosition, size),
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [Colors.white, hueColor],
                            ),
                          ),
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Colors.black],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: context.komaHairline(
                            Colors.white.withValues(alpha: 0.16),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: thumbX - 12,
                  top: thumbY - 12,
                  child: IgnorePointer(
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: hsv.toColor(),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HueSliderBar extends StatelessWidget {
  const _HueSliderBar({
    required this.hue,
    required this.onChanged,
  });

  final double hue;
  final ValueChanged<double> onChanged;

  static const List<Color> _spectrum = <Color>[
    Color(0xFFFF0000),
    Color(0xFFFFFF00),
    Color(0xFF00FF00),
    Color(0xFF00FFFF),
    Color(0xFF0000FF),
    Color(0xFFFF00FF),
    Color(0xFFFF0000),
  ];

  void _handleX(double dx, double width) {
    final ratio = (dx / width).clamp(0.0, 1.0);
    onChanged(ratio * 360.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final thumbX = ((hue / 360.0) * width).clamp(12.0, width - 12.0);
        final pureHue = HSVColor.fromAHSV(1.0, hue, 1.0, 1.0).toColor();

        return GestureDetector(
          onPanDown: (d) => _handleX(d.localPosition.dx, width),
          onPanUpdate: (d) => _handleX(d.localPosition.dx, width),
          child: SizedBox(
            height: 32,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  height: 16,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    gradient: const LinearGradient(colors: _spectrum),
                    border: Border.all(
                      color: context.komaHairline(
                        Colors.white.withValues(alpha: 0.16),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: thumbX - 12,
                  child: IgnorePointer(
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: pureHue,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.40),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
