import 'package:material_ui/material_ui.dart';

import 'koma_vector_logo.dart';

/// The Koma brand mark as vector art.
///
/// Renders the smooth Bézier vector mark from [KomaVectorLogo] (matching the
/// splash screen and Profile header) sized by [height] and tinted to the active
/// theme's primary text colour.
class KomaMark extends StatelessWidget {
  const KomaMark({super.key, this.height = 24, this.color});

  /// Rendered height. Width follows the mark's own 226:158 aspect.
  final double height;

  /// Overrides the tint. Defaults to the theme's primary text colour, which is
  /// what the wordmark next to it uses.
  final Color? color;

  static const String asset = 'assets/logo/koma_mark.svg';

  /// Aspect ratio of the artwork's viewBox, so callers can reserve space
  /// without measuring the rendered widget.
  static const double aspectRatio = 226 / 158;

  static double widthFor(double height) => height * aspectRatio;

  @override
  Widget build(BuildContext context) {
    return KomaVectorLogo(
      width: widthFor(height),
      color: color,
      showWordmark: false,
    );
  }
}
