import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/reader_mode.dart';

/// Renders a [ReaderMode]'s dedicated SVG icon (assets/logo/SVG_ICONS/)
/// tinted with [color] at [size]. The source SVGs are filled solid, so
/// the tint owns the whole glyph; used by the reader's mode toggle and
/// the reading-mode sheet where a monochrome icon must follow the
/// surrounding tone (white in reader chrome, brand/neutral in the sheet).
class ReaderModeIcon extends StatelessWidget {
  const ReaderModeIcon({
    super.key,
    required this.mode,
    this.size = 24,
    this.color,
  });

  final ReaderMode mode;
  final double size;
  final Color? color;

  static String assetFor(ReaderMode mode) => switch (mode) {
        ReaderMode.ltr => 'assets/logo/SVG_ICONS/LeftToRight.svg',
        ReaderMode.rtl => 'assets/logo/SVG_ICONS/RightToLeft.svg',
        ReaderMode.vertical => 'assets/logo/SVG_ICONS/Vertical.svg',
      };

  @override
  Widget build(BuildContext context) {
    final tint = color ?? IconTheme.of(context).color ?? Colors.white;
    return SvgPicture.asset(
      assetFor(mode),
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
    );
  }
}
