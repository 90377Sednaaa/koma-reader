import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

/// Bundled brand face. Declared as a font family in `pubspec.yaml`; the name
/// lives here so the styles and the [ThemeData] cannot drift apart.
const String kKomaFontFamily = 'Poppins';

/// The app's type scale.
///
/// Before this table every surface picked its own number, which left the app
/// with 29 distinct font sizes for about a dozen jobs - the same "row title"
/// existed at 14, 14.5 and 15, and the same "section title" at 17/w700,
/// 17/w800, 18/w700 and 18/w800. Pick a [role], never a number.
///
/// Nine sizes carry fourteen roles:
///
/// | size | roles |
/// |------|-------|
/// | 10   | [eyebrow], [badge] |
/// | 11   | [meta] |
/// | 12   | [label] |
/// | 13   | [bodySmall], [bodySmallStrong] |
/// | 14   | [body], [bodyStrong], [button] |
/// | 16   | [field], [subtitle] |
/// | 18   | [title] |
/// | 22   | [headline] |
/// | 26   | [display] |
///
/// Use [KomaTextStyles] (via `context.komaText`) for the themed, coloured
/// form; these constants are the structural half and carry no ink.
class KomaText {
  KomaText._();

  /// Screen-reader and layout code that needs the raw number for a rung.
  static const double sizeEyebrow = 10;
  static const double sizeMeta = 11;
  static const double sizeLabel = 12;
  static const double sizeBodySmall = 13;
  static const double sizeBody = 14;
  static const double sizeSubtitle = 16;

  /// The 16px rung reused for typed text.
  static const double sizeField = sizeSubtitle;
  static const double sizeButton = sizeBody;
  static const double sizeTitle = 18;
  static const double sizeHeadline = 22;
  static const double sizeDisplay = 26;

  /// Uppercase group label above a cluster of settings or filters, and the
  /// compact counter that rides inside a badge.
  static const TextStyle eyebrow = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeEyebrow,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.9,
    height: 1.2,
  );

  /// Numeric badge on a coloured pill or cover.
  static const TextStyle badge = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeEyebrow,
    fontWeight: FontWeight.w700,
    height: 1.1,
  );

  /// Secondary facts: timestamps, source names, chapter and page counts.
  static const TextStyle meta = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeMeta,
    fontWeight: FontWeight.w400,
    height: 1.3,
  );

  /// Chip, tab, nav-bar and inline-action label. The workhorse of the chrome.
  static const TextStyle label = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeLabel,
    fontWeight: FontWeight.w500,
    height: 1.25,
  );

  /// Dense row subtitle and grid-card caption.
  static const TextStyle bodySmall = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeBodySmall,
    fontWeight: FontWeight.w400,
    height: 1.35,
  );

  /// Compact card title: same rung as [bodySmall], primary ink and weight.
  static const TextStyle bodySmallStrong = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeBodySmall,
    fontWeight: FontWeight.w600,
    height: 1.25,
  );

  /// Reading copy: synopsis paragraphs, helper text, dialog bodies.
  static const TextStyle body = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeBody,
    fontWeight: FontWeight.w400,
    height: 1.5,
  );

  /// A row or card title at body size - the hierarchy comes from weight.
  static const TextStyle bodyStrong = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeBody,
    fontWeight: FontWeight.w600,
    height: 1.35,
  );

  /// Value typed into a text field, and the primary search input.
  static const TextStyle field = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeField,
    fontWeight: FontWeight.w400,
    height: 1.3,
  );

  /// Button label across Filled, Tonal, Outlined, and Text buttons.
  static const TextStyle button = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeButton,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );

  /// Card, list-tile and dialog title sitting one rung above body copy.
  static const TextStyle subtitle = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeField,
    fontWeight: FontWeight.w600,
    height: 1.3,
  );

  /// Section header, glass-sheet header and pushed-screen app-bar title.
  static const TextStyle title = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeTitle,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
    height: 1.25,
  );

  /// Screen title inside scrolling content (Home, Library, Search, Profile).
  static const TextStyle headline = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeHeadline,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.3,
    height: 1.2,
  );

  /// Hero title on the Home carousel.
  static const TextStyle display = TextStyle(
    fontFamily: kKomaFontFamily,
    fontSize: sizeDisplay,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    height: 1.12,
  );
}

/// [KomaText] roles resolved against the active palette.
///
/// Ink is part of the role, not the call site: [meta] and [bodySmall] are
/// secondary information and always read as [KomaColors.textMuted], while
/// [title], [body] and friends carry [KomaColors.textPrimary]. That keeps a
/// synopsis from rendering in the same washed-out grey as a timestamp.
///
/// Reach it with `context.komaText`.
@immutable
class KomaTextStyles {
  const KomaTextStyles(this._colors);

  final KomaColors _colors;

  KomaColors get colors => _colors;

  TextStyle get eyebrow => KomaText.eyebrow.copyWith(color: _colors.textMuted);

  TextStyle get badge => KomaText.badge;

  TextStyle get meta => KomaText.meta.copyWith(color: _colors.textMuted);

  TextStyle get label => KomaText.label.copyWith(color: _colors.textPrimary);

  TextStyle get bodySmall => KomaText.bodySmall.copyWith(color: _colors.textMuted);

  TextStyle get bodySmallStrong =>
      KomaText.bodySmallStrong.copyWith(color: _colors.textPrimary);

  TextStyle get body => KomaText.body.copyWith(color: _colors.textPrimary);

  TextStyle get bodyStrong =>
      KomaText.bodyStrong.copyWith(color: _colors.textPrimary);

  TextStyle get field => KomaText.field.copyWith(color: _colors.textPrimary);

  TextStyle get button => KomaText.button.copyWith(color: _colors.onPrimary);

  TextStyle get subtitle => KomaText.subtitle.copyWith(color: _colors.textPrimary);

  TextStyle get title => KomaText.title.copyWith(color: _colors.textPrimary);

  TextStyle get headline =>
      KomaText.headline.copyWith(color: _colors.textPrimary);

  TextStyle get display => KomaText.display.copyWith(color: _colors.textPrimary);

  @override
  bool operator ==(Object other) =>
      other is KomaTextStyles && other._colors == _colors;

  @override
  int get hashCode => _colors.hashCode;
}

/// Palette-aware access to the [KomaText] scale: `context.komaText.title`.
extension KomaTypography on BuildContext {
  KomaTextStyles get komaText => KomaTextStyles(komaColors);
}

/// The single [TextTheme] every [ThemeData] is built from.
///
/// Material widgets (ListTile subtitles, dialogs, tooltips) read these, so
/// they must describe the same system as [KomaText] instead of falling back
/// to the Material defaults the app never uses anywhere else.
TextTheme buildKomaTextTheme(TextTheme base, KomaColors colors) {
  final ink = colors.textPrimary;
  final muted = colors.textMuted;

  return base.copyWith(
    displayLarge: KomaText.display.copyWith(color: ink),
    displayMedium: KomaText.display.copyWith(color: ink),
    displaySmall: KomaText.headline.copyWith(color: ink),
    headlineLarge: KomaText.headline.copyWith(color: ink),
    headlineMedium: KomaText.headline.copyWith(color: ink),
    headlineSmall: KomaText.title.copyWith(color: ink),
    titleLarge: KomaText.title.copyWith(color: ink),
    titleMedium: KomaText.subtitle.copyWith(color: ink),
    titleSmall: KomaText.bodyStrong.copyWith(color: ink),
    bodyLarge: KomaText.body.copyWith(color: ink),
    // The larger body rung carries primary ink; the smaller one is the
    // secondary voice. These used to be inverted, which is why a synopsis
    // paragraph and the timestamp under it rendered the same grey.
    bodyMedium: KomaText.bodySmall.copyWith(color: muted),
    bodySmall: KomaText.meta.copyWith(color: muted),
    labelLarge: KomaText.button.copyWith(color: ink),
    labelMedium: KomaText.label.copyWith(color: ink),
    labelSmall: KomaText.meta.copyWith(color: muted),
  );
}
