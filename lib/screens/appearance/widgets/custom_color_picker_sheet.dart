import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../theme/app_theme.dart';
import '../../../theme/koma_typography.dart';
import '../../../widgets/glass/koma_glass_sheet.dart';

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

/// Presents an intuitive, tactile glass bottom sheet allowing the user to pick
/// any custom primary accent color via 2D Saturation/Value pad, rainbow Hue
/// slider, curated quick swatches, or direct `#RRGGBB` hex input.
Future<Color?> showCustomColorPickerSheet(
  BuildContext context, {
  required Color initialColor,
}) {
  return showKomaSheetModal<Color>(
    context: context,
    builder: (_) => _CustomColorPickerSheet(initialColor: initialColor),
  );
}

class _CustomColorPickerSheet extends StatefulWidget {
  const _CustomColorPickerSheet({required this.initialColor});

  final Color initialColor;

  @override
  State<_CustomColorPickerSheet> createState() =>
      _CustomColorPickerSheetState();
}

class _CustomColorPickerSheetState extends State<_CustomColorPickerSheet> {
  late HSVColor _hsv;
  late final TextEditingController _hexController;
  String? _hexError;

  Color get _currentColor => _hsv.toColor();

  Color get _onCurrentColor => _currentColor.computeLuminance() > 0.5
      ? const Color(0xFF101216)
      : Colors.white;

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initialColor);
    _hexController = TextEditingController(text: formatHexColor(_currentColor));
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _updateHsv(HSVColor next, {bool syncHex = true}) {
    setState(() {
      _hsv = next;
      _hexError = null;
    });
    if (syncHex) {
      final hex = formatHexColor(next.toColor());
      _hexController.value = TextEditingValue(
        text: hex,
        selection: TextSelection.collapsed(offset: hex.length),
      );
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
    final picked = _currentColor;
    final onPicked = _onCurrentColor;

    return KomaGlassSheet(
      title: 'Custom accent color',
      subtitle: 'Pick any primary accent across buttons, tabs, and highlights.',
      avoidKeyboard: true,
      maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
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
                  minimumSize: const Size(0, 46),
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
                  Navigator.of(context).pop(picked);
                },
                style: FilledButton.styleFrom(
                  backgroundColor: picked,
                  foregroundColor: onPicked,
                  elevation: 0,
                  shadowColor: Colors.transparent,
                  minimumSize: const Size(0, 46),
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
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Live UI mini preview strip
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: context.komaHairline(const Color(0x16FFFFFF)),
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
                        color: Colors.white.withValues(alpha: 0.25),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          formatHexColor(picked),
                          style: context.komaText.bodyStrong.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          'Live accent preview',
                          style: context.komaText.meta,
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: picked,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Read',
                      style: context.komaText.label.copyWith(
                        color: onPicked,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 2D Saturation × Value gradient canvas
            _SaturationValuePad(
              hsv: _hsv,
              onChanged: (sat, val) => _updateHsv(
                _hsv.withSaturation(sat).withValue(val),
              ),
            ),
            const SizedBox(height: 14),

            // Full-spectrum Hue slider bar
            _HueSliderBar(
              hue: _hsv.hue,
              onChanged: (hue) => _updateHsv(_hsv.withHue(hue)),
            ),
            const SizedBox(height: 16),

            // Curated quick-pick swatches
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _kQuickSwatches.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final swatch = _kQuickSwatches[index];
                  final selected =
                      swatch.toARGB32() == picked.toARGB32();
                  return GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _updateHsv(HSVColor.fromColor(swatch));
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: swatch,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected
                              ? colors.textPrimary
                              : Colors.white.withValues(alpha: 0.22),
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
            const SizedBox(height: 16),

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
                labelText: 'Hex color',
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
                        color: Colors.white.withValues(alpha: 0.24),
                      ),
                    ),
                  ),
                ),
              ),
              onChanged: _onHexChanged,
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
                          color: Colors.white.withValues(alpha: 0.16),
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
                      color: Colors.white.withValues(alpha: 0.16),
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
