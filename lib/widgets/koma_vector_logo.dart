import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme/app_theme.dart';

/// Pure vector Koma brand mark extracted from the official splash vector paths
/// (`コマ` katakana, twin orbital swoosh rings, top-right 4-point star, and
/// optional `— K O M A —` wordmark). Renders cleanly on a transparent canvas
/// and adapts automatically to dark and light themes.
class KomaVectorLogo extends StatelessWidget {
  const KomaVectorLogo({
    super.key,
    this.width = 132,
    this.color,
    this.showWordmark = true,
  });

  final double width;
  final Color? color;
  final bool showWordmark;

  static const String _markWithWordmarkSvg = '''
<svg viewBox="86 308 226 196" width="226" height="196" xmlns="http://www.w3.org/2000/svg">
  <!-- Top orbital swoosh -->
  <path d="M 160,342 C 198,315 247,305 264,319 C 272,326 269,339 261,347 C 264,337 262,328 253,324 C 234,316 196,325 160,342 Z" fill="#ffffff"/>
  <!-- Bottom orbital swoosh -->
  <path d="M 101,416 C 86,435 90,460 120,461 C 155,462 196,445 223,430 C 191,443 151,452 124,448 C 103,445 96,432 101,416 Z" fill="#ffffff"/>
  <!-- Katakana "コ" -->
  <path d="M 118,352 H 171 A 18,18 0 0 1 189,370 V 409 A 18,18 0 0 1 171,427 H 120 A 10.5,10.5 0 0 1 109.5,416.5 A 10.5,10.5 0 0 1 120,406 H 162 A 6,6 0 0 0 168,400 V 379 A 6,6 0 0 0 162,373 H 118 A 10.5,10.5 0 0 1 107.5,362.5 A 10.5,10.5 0 0 1 118,352 Z" fill="#ffffff"/>
  <!-- Katakana "マ" -->
  <path d="M 207,352 H 273 C 284.5,352 289.5,365 281.5,374 L 251.5,407.5 L 260,416 A 10.2,10.2 0 0 1 260,430.5 A 10.2,10.2 0 0 1 245.5,430.5 L 213.5,398.5 A 10.2,10.2 0 0 1 213.5,384 A 10.2,10.2 0 0 1 228,384 L 237,393 L 255,373 H 207 A 10.5,10.5 0 0 1 196.5,362.5 A 10.5,10.5 0 0 1 207,352 Z" fill="#ffffff"/>
  <!-- Top-right 4-point star -->
  <g transform="translate(294, 344)">
    <path d="M 0,-15 C 0.9,-3.8 3.8,-0.9 15,0 C 3.8,0.9 0.9,3.8 0,15 C -0.9,3.8 -3.8,0.9 -15,0 C -3.8,-0.9 -0.9,-3.8 0,-15 Z" fill="#ffffff"/>
  </g>
  <!-- Subtitle: "— K O M A —" -->
  <g transform="translate(0, 487)">
    <path d="M 104,0.6 L 134,0 L 134,1.6 L 104,1.0 Z" fill="#ffffff" fill-opacity="0.65"/>
    <g fill="#ffffff" transform="translate(156.5, -5.5)">
      <path d="M 0,0 H 1.8 V 5.4 L 6.8,0 H 9.1 L 4.7,4.7 L 9.4,11.5 H 7.2 L 3.4,5.9 L 1.8,7.6 V 11.5 H 0 V 0 Z"/>
      <path d="M 25.8,-0.2 C 29.1,-0.2 31.4,2.2 31.4,5.75 C 31.4,9.3 29.1,11.7 25.8,11.7 C 22.5,11.7 20.2,9.3 20.2,5.75 C 20.2,2.2 22.5,-0.2 25.8,-0.2 Z M 25.8,1.4 C 23.5,1.4 22.0,3.2 22.0,5.75 C 22.0,8.3 23.5,10.1 25.8,10.1 C 28.1,10.1 29.6,8.3 29.6,5.75 C 29.6,3.2 28.1,1.4 25.8,1.4 Z"/>
      <path d="M 44.5,0 H 46.8 L 50.4,8.8 L 54.0,0 H 56.3 V 11.5 H 54.6 V 3.1 L 51.1,11.5 H 49.7 L 46.2,3.1 V 11.5 H 44.5 V 0 Z"/>
      <path d="M 73.2,0 H 75.1 L 79.6,11.5 H 77.7 L 76.6,8.5 H 71.6 L 70.5,11.5 H 68.6 L 73.2,0 Z M 74.1,2.1 L 72.2,7.0 H 76.0 L 74.1,2.1 Z"/>
    </g>
    <path d="M 256,0 L 286,0.6 L 286,1.0 L 256,1.6 Z" fill="#ffffff" fill-opacity="0.65"/>
  </g>
</svg>
''';

  static const String _markOnlySvg = '''
<svg viewBox="86 308 226 158" width="226" height="158" xmlns="http://www.w3.org/2000/svg">
  <path d="M 160,342 C 198,315 247,305 264,319 C 272,326 269,339 261,347 C 264,337 262,328 253,324 C 234,316 196,325 160,342 Z" fill="#ffffff"/>
  <path d="M 101,416 C 86,435 90,460 120,461 C 155,462 196,445 223,430 C 191,443 151,452 124,448 C 103,445 96,432 101,416 Z" fill="#ffffff"/>
  <path d="M 118,352 H 171 A 18,18 0 0 1 189,370 V 409 A 18,18 0 0 1 171,427 H 120 A 10.5,10.5 0 0 1 109.5,416.5 A 10.5,10.5 0 0 1 120,406 H 162 A 6,6 0 0 0 168,400 V 379 A 6,6 0 0 0 162,373 H 118 A 10.5,10.5 0 0 1 107.5,362.5 A 10.5,10.5 0 0 1 118,352 Z" fill="#ffffff"/>
  <path d="M 207,352 H 273 C 284.5,352 289.5,365 281.5,374 L 251.5,407.5 L 260,416 A 10.2,10.2 0 0 1 260,430.5 A 10.2,10.2 0 0 1 245.5,430.5 L 213.5,398.5 A 10.2,10.2 0 0 1 213.5,384 A 10.2,10.2 0 0 1 228,384 L 237,393 L 255,373 H 207 A 10.5,10.5 0 0 1 196.5,362.5 A 10.5,10.5 0 0 1 207,352 Z" fill="#ffffff"/>
  <g transform="translate(294, 344)">
    <path d="M 0,-15 C 0.9,-3.8 3.8,-0.9 15,0 C 3.8,0.9 0.9,3.8 0,15 C -0.9,3.8 -3.8,0.9 -15,0 C -3.8,-0.9 -0.9,-3.8 0,-15 Z" fill="#ffffff"/>
  </g>
</svg>
''';

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? context.komaColors.textPrimary;
    final aspect = showWordmark ? (226.0 / 196.0) : (226.0 / 158.0);
    return SvgPicture.string(
      showWordmark ? _markWithWordmarkSvg : _markOnlySvg,
      width: width,
      height: width / aspect,
      fit: BoxFit.contain,
      colorFilter: ColorFilter.mode(effectiveColor, BlendMode.srcIn),
      semanticsLabel: 'Koma logo',
    );
  }
}
