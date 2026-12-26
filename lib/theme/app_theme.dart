import 'package:material_ui/material_ui.dart';

import '../widgets/shell_metrics.dart';
import 'cover_theme_service.dart';
import 'koma_typography.dart';

/// Fixed brand accents shared by default Koma themes. The neutral surfaces and
/// dynamic palette accents travel through each ThemeData as [KomaColors]
/// via [ThemeExtension].
class AppColors {
  AppColors._();

  /// Primary brand accent (violet).
  static const Color primary = Color(0xFF7C4DFF);

  /// Secondary accent (pink) - sales, highlights.
  static const Color secondary = Color(0xFFFF5370);

  /// Success / owned state.
  static const Color success = Color(0xFF4CAF50);

  /// Warning / rental countdown.
  static const Color warning = Color(0xFFFFB74D);

  /// Destructive / delete action red (consistent across all theme presets).
  static const Color danger = Color(0xFFFF5370);
}

/// Curated appearance color palettes matching Mihon's theme selection,
/// plus [custom] for user-picked accent colors.
enum AppThemePreset {
  defaultViolet,
  catppuccin,
  nord,
  sakura,
  emerald,
  midnightDusk,
  tachiyomiBlue,
  monochrome,
  custom,
}

/// Human-readable labels and primary/secondary colors for presets.
extension AppThemePresetExtension on AppThemePreset {
  String get label => switch (this) {
        AppThemePreset.defaultViolet => 'Default',
        AppThemePreset.catppuccin => 'Catppuccin',
        AppThemePreset.nord => 'Nord',
        AppThemePreset.sakura => 'Sakura',
        AppThemePreset.emerald => 'Green Apple',
        AppThemePreset.midnightDusk => 'Midnight Dusk',
        AppThemePreset.tachiyomiBlue => 'Tachiyomi Blue',
        AppThemePreset.monochrome => 'Monochrome',
        AppThemePreset.custom => 'Custom',
      };

  Color get primary => switch (this) {
        AppThemePreset.defaultViolet => const Color(0xFF7C4DFF),
        AppThemePreset.catppuccin => const Color(0xFFB4BEFE),
        AppThemePreset.nord => const Color(0xFF88C0D0),
        AppThemePreset.sakura => const Color(0xFFFF5252),
        AppThemePreset.emerald => const Color(0xFF00C853),
        AppThemePreset.midnightDusk => const Color(0xFF5C6BC0),
        AppThemePreset.tachiyomiBlue => const Color(0xFF2196F3),
        AppThemePreset.monochrome => const Color(0xFF90A4AE),
        AppThemePreset.custom => AppColors.primary,
      };

  Color get secondary => switch (this) {
        AppThemePreset.defaultViolet => const Color(0xFFFF5370),
        AppThemePreset.catppuccin => const Color(0xFFFAB387),
        AppThemePreset.nord => const Color(0xFFBF616A),
        AppThemePreset.sakura => const Color(0xFFFF80AB),
        AppThemePreset.emerald => const Color(0xFF00E676),
        AppThemePreset.midnightDusk => const Color(0xFFFFD54F),
        AppThemePreset.tachiyomiBlue => const Color(0xFFFF9800),
        AppThemePreset.monochrome => const Color(0xFFCFD8DC),
        AppThemePreset.custom => AppColors.secondary,
      };
}

/// Theme-dependent neutrals and dynamic brand accents. Read them with
/// [komaColors] so widgets follow the active theme and preset instead
/// of hard-coded values.
@immutable
class KomaColors extends ThemeExtension<KomaColors> {
  const KomaColors({
    this.primary = AppColors.primary,
    this.secondary = AppColors.secondary,
    required this.background,
    required this.surface,
    required this.surfaceHigh,
    required this.textPrimary,
    required this.textMuted,
  });

  /// Dynamic primary accent for the active preset.
  final Color primary;

  /// Dynamic secondary accent for the active preset.
  final Color secondary;

  /// Level 0 - main app background.
  final Color background;

  /// Level 1 - cards, nav, surfaces.
  final Color surface;

  /// Level 2 - modals, overlays.
  final Color surfaceHigh;

  /// Headings and primary content.
  final Color textPrimary;

  /// Muted body text.
  final Color textMuted;

  /// Readable foreground on top of [primary]: white on dark accents,
  /// near-black on light ones. Replaces hardcoded `Colors.white` labels,
  /// which turned into invisible white-on-lime for light presets.
  Color get onPrimary =>
      primary.computeLuminance() > 0.5 ? const Color(0xFF101216) : Colors.white;

  /// Readable foreground on top of [secondary]: white on dark accents,
  /// near-black on bright ones (e.g. Midnight Dusk yellow, Monochrome silver).
  Color get onSecondary => secondary.computeLuminance() > 0.5
      ? const Color(0xFF101216)
      : Colors.white;

  /// Constant destructive / error rose across every theme preset.
  Color get danger => AppColors.danger;

  @override
  KomaColors copyWith({
    Color? primary,
    Color? secondary,
    Color? background,
    Color? surface,
    Color? surfaceHigh,
    Color? textPrimary,
    Color? textMuted,
  }) {
    return KomaColors(
      primary: primary ?? this.primary,
      secondary: secondary ?? this.secondary,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      surfaceHigh: surfaceHigh ?? this.surfaceHigh,
      textPrimary: textPrimary ?? this.textPrimary,
      textMuted: textMuted ?? this.textMuted,
    );
  }

  @override
  KomaColors lerp(KomaColors? other, double t) {
    if (other == null) return this;
    return KomaColors(
      primary: Color.lerp(primary, other.primary, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceHigh: Color.lerp(surfaceHigh, other.surfaceHigh, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is KomaColors &&
      other.primary == primary &&
      other.secondary == secondary &&
      other.background == background &&
      other.surface == surface &&
      other.surfaceHigh == surfaceHigh &&
      other.textPrimary == textPrimary &&
      other.textMuted == textMuted;

  @override
  int get hashCode => Object.hash(
        primary,
        secondary,
        background,
        surface,
        surfaceHigh,
        textPrimary,
        textMuted,
      );
}

/// Palette lookups for the active theme. Falls back to Pure Dark when a
/// widget is built without a Koma ThemeData.
extension KomaColorsContext on BuildContext {
  KomaColors get komaColors =>
      Theme.of(this).extension<KomaColors>() ?? AppTheme.pureDarkPalette;

  /// Brightness-aware stroke for dividers, card outlines and separators.
  Color komaHairline(Color darkStroke) =>
      Theme.of(this).brightness == Brightness.light
          ? AppTheme.lightHairline
          : darkStroke;
}

/// Snappy, GPU-optimized simple fade-in / fade-out page transition.
///
/// Uses a clean `180ms` ease-out fade with zero slide, scale, or bounce:
/// - Caches and disposes its [CurvedAnimation] in a stateful wrapper.
/// - Wraps the route subtree in a [RepaintBoundary] so pushing avoids redundant
///   repaints while still letting newly loaded covers/content appear live.
/// - Snapshots the outgoing route into a single flat GPU texture via
///   [SnapshotWidget] (`SnapshotMode.permissive`) during pop fade-out so
///   `BackdropFilter`s and complex page trees never re-blur or stall on exit.
class KomaSharedAxisPageTransitionsBuilder extends PageTransitionsBuilder {
  const KomaSharedAxisPageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _KomaFadePageTransition(
      animation: animation,
      allowSnapshotting: route.allowSnapshotting,
      child: child,
    );
  }
}

class _KomaFadePageTransition extends StatefulWidget {
  const _KomaFadePageTransition({
    required this.animation,
    required this.allowSnapshotting,
    required this.child,
  });

  final Animation<double> animation;
  final bool allowSnapshotting;
  final Widget child;

  @override
  State<_KomaFadePageTransition> createState() =>
      _KomaFadePageTransitionState();
}

class _KomaFadePageTransitionState extends State<_KomaFadePageTransition> {
  final SnapshotController _snapshotController = SnapshotController();
  late CurvedAnimation _opacity;

  @override
  void initState() {
    super.initState();
    _attachAnimation(widget.animation);
  }

  @override
  void didUpdateWidget(covariant _KomaFadePageTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_onStatusChanged);
      _opacity.dispose();
      _attachAnimation(widget.animation);
    } else if (oldWidget.allowSnapshotting != widget.allowSnapshotting) {
      _syncSnapshot(widget.animation.status);
    }
  }

  void _attachAnimation(Animation<double> animation) {
    _opacity = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOut,
      reverseCurve: Curves.easeOut,
    );
    animation.addStatusListener(_onStatusChanged);
    _syncSnapshot(animation.status);
  }

  void _onStatusChanged(AnimationStatus status) => _syncSnapshot(status);

  void _syncSnapshot(AnimationStatus status) {
    // Freeze the already-rendered route into a single GPU texture during pop
    // fade-out; keep entering routes live so async covers/content paint immediately.
    _snapshotController.allowSnapshotting =
        widget.allowSnapshotting && status == AnimationStatus.reverse;
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatusChanged);
    _opacity.dispose();
    _snapshotController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SnapshotWidget(
        controller: _snapshotController,
        mode: SnapshotMode.permissive,
        child: RepaintBoundary(child: widget.child),
      ),
    );
  }
}

/// Global themes for the Koma app with dynamic [AppThemePreset] support.
class AppTheme {
  AppTheme._();

  /// Default dark look.
  static const pureDarkPalette = KomaColors(
    primary: AppColors.primary,
    secondary: AppColors.secondary,
    background: Color(0xFF0E0F13),
    surface: Color(0xFF1A1C23),
    surfaceHigh: Color(0xFF252833),
    textPrimary: Color(0xFFFFFFFF),
    textMuted: Color(0xFF9AA0A6),
  );

  /// OLED-friendly variant: true black canvas with near-black surfaces.
  static const mattBlackPalette = KomaColors(
    primary: AppColors.primary,
    secondary: AppColors.secondary,
    background: Color(0xFF000000),
    surface: Color(0xFF0A0A0C),
    surfaceHigh: Color(0xFF141417),
    textPrimary: Color(0xFFFFFFFF),
    textMuted: Color(0xFF9AA0A6),
  );

  /// Daylight palette.
  static const lightPalette = KomaColors(
    primary: AppColors.primary,
    secondary: AppColors.secondary,
    background: Color(0xFFF6F7FB),
    surface: Color(0xFFFFFFFF),
    surfaceHigh: Color(0xFFEEF0F6),
    textPrimary: Color(0xFF14161C),
    textMuted: Color(0xFF5F6673),
  );

  /// Hairline stroke used where the dark themes lean on surfaceHigh.
  static const lightHairline = Color(0xFFE2E5EC);

  static ThemeData get pureDark => buildTheme(
        preset: AppThemePreset.defaultViolet,
        brightness: Brightness.dark,
        pureBlack: false,
      );

  static ThemeData get mattBlack => buildTheme(
        preset: AppThemePreset.defaultViolet,
        brightness: Brightness.dark,
        pureBlack: true,
      );

  static ThemeData get light => buildTheme(
        preset: AppThemePreset.defaultViolet,
        brightness: Brightness.light,
      );

  static final Map<int, ColorScheme> _seedSchemeCache = <int, ColorScheme>{};
  static final Map<int, KomaColors> _paletteCache = <int, KomaColors>{};
  static final Map<int, ThemeData> _themeCache = <int, ThemeData>{};

  static ColorScheme _cachedSeedScheme(
    Color seedColor,
    Brightness brightness,
    DynamicSchemeVariant variant,
  ) {
    final key = Object.hash(seedColor.toARGB32(), brightness, variant);
    final hit = _seedSchemeCache[key];
    if (hit != null) return hit;
    if (_seedSchemeCache.length >= 96) {
      _seedSchemeCache.remove(_seedSchemeCache.keys.first);
    }
    return _seedSchemeCache[key] = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: brightness,
      dynamicSchemeVariant: variant,
    );
  }

  static double _contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  /// Resolves the full [KomaColors] palette for the given preset, brightness,
  /// optional custom per-role overrides, and optional surface tinting.
  static KomaColors resolvePalette({
    required AppThemePreset preset,
    required Brightness brightness,
    bool pureBlack = false,
    Color? customPrimary,
    Color? customSecondary,
    Color? customSurface,
    Color? customBackground,
    bool tintSurfaces = false,
    CoverPaletteStyle paletteStyle = CoverPaletteStyle.tonalSpot,
  }) {
    final cacheKey = Object.hash(
      preset,
      brightness,
      pureBlack,
      customPrimary?.toARGB32(),
      customSecondary?.toARGB32(),
      customSurface?.toARGB32(),
      customBackground?.toARGB32(),
      tintSurfaces,
      paletteStyle,
    );
    final cached = _paletteCache[cacheKey];
    if (cached != null) return cached;

    final isLight = brightness == Brightness.light;
    final basePalette = isLight
        ? lightPalette
        : (pureBlack ? mattBlackPalette : pureDarkPalette);

    final effectivePrimary =
        (preset == AppThemePreset.custom && customPrimary != null)
            ? customPrimary.withValues(alpha: 1.0)
            : preset.primary;

    final seedScheme = (preset == AppThemePreset.custom || tintSurfaces)
        ? _cachedSeedScheme(
            effectivePrimary,
            brightness,
            paletteStyle.schemeVariant,
          )
        : null;

    final effectiveSecondary = preset == AppThemePreset.custom
        ? (customSecondary?.withValues(alpha: 1.0) ?? seedScheme!.secondary)
        : preset.secondary;

    Color effectiveBackground = basePalette.background;
    Color effectiveSurface = basePalette.surface;
    Color effectiveSurfaceHigh = basePalette.surfaceHigh;

    if (tintSurfaces) {
      if (isLight) {
        effectiveBackground = Color.alphaBlend(
          effectivePrimary.withValues(alpha: 0.03),
          lightPalette.background,
        );
        effectiveSurface = Color.alphaBlend(
          effectivePrimary.withValues(alpha: 0.02),
          lightPalette.surface,
        );
        effectiveSurfaceHigh = Color.alphaBlend(
          effectivePrimary.withValues(alpha: 0.065),
          lightPalette.surfaceHigh,
        );
      } else if (pureBlack) {
        effectiveBackground = const Color(0xFF000000);
        effectiveSurface = Color.alphaBlend(
          effectivePrimary.withValues(alpha: 0.05),
          const Color(0xFF0A0A0C),
        );
        effectiveSurfaceHigh = Color.alphaBlend(
          effectivePrimary.withValues(alpha: 0.08),
          const Color(0xFF141417),
        );
      } else {
        effectiveBackground = Color.alphaBlend(
          effectivePrimary.withValues(alpha: 0.04),
          pureDarkPalette.background,
        );
        effectiveSurface = Color.alphaBlend(
          effectivePrimary.withValues(alpha: 0.07),
          pureDarkPalette.surface,
        );
        effectiveSurfaceHigh = Color.alphaBlend(
          effectivePrimary.withValues(alpha: 0.10),
          pureDarkPalette.surfaceHigh,
        );
      }
    }

    if (preset == AppThemePreset.custom && customBackground != null) {
      effectiveBackground = customBackground.withValues(alpha: 1.0);
    }

    if (preset == AppThemePreset.custom && customSurface != null) {
      final opaqueSurface = customSurface.withValues(alpha: 1.0);
      effectiveSurface = opaqueSurface;
      final hsl = HSLColor.fromColor(opaqueSurface);
      final surfaceIsLight = opaqueSurface.computeLuminance() > 0.45;
      final nextL = (hsl.lightness + (surfaceIsLight ? -0.05 : 0.06))
          .clamp(0.0, 1.0);
      effectiveSurfaceHigh = hsl.withLightness(nextL).toColor();
    }

    final surfaceIsLight = effectiveSurface.computeLuminance() > 0.45;
    final textPrimary =
        surfaceIsLight ? const Color(0xFF14161C) : const Color(0xFFFFFFFF);
    final baseMuted =
        surfaceIsLight ? const Color(0xFF5F6673) : const Color(0xFF9AA0A6);
    Color textMuted = baseMuted;
    if (tintSurfaces) {
      final tintedMuted = Color.alphaBlend(
        effectivePrimary.withValues(alpha: 0.10),
        baseMuted,
      );
      if (_contrastRatio(tintedMuted, effectiveSurface) >= 4.5 &&
          _contrastRatio(tintedMuted, effectiveBackground) >= 4.5) {
        textMuted = tintedMuted;
      }
    } else if (_contrastRatio(textMuted, effectiveSurface) < 4.5) {
      textMuted =
          surfaceIsLight ? const Color(0xFF424854) : const Color(0xFFB5BBC2);
    }

    final resolved = KomaColors(
      primary: effectivePrimary,
      secondary: effectiveSecondary,
      background: effectiveBackground,
      surface: effectiveSurface,
      surfaceHigh: effectiveSurfaceHigh,
      textPrimary: textPrimary,
      textMuted: textMuted,
    );
    if (_paletteCache.length >= 160) {
      _paletteCache.remove(_paletteCache.keys.first);
    }
    return _paletteCache[cacheKey] = resolved;
  }

  /// Builds a [ThemeData] tailored to [preset], [brightness], optional
  /// AMOLED [pureBlack], optional custom per-role overrides when [preset] is
  /// [AppThemePreset.custom], and optional accent [tintSurfaces].
  static ThemeData buildTheme({
    required AppThemePreset preset,
    required Brightness brightness,
    bool pureBlack = false,
    Color? customPrimary,
    Color? customSecondary,
    Color? customSurface,
    Color? customBackground,
    bool tintSurfaces = false,
    CoverPaletteStyle paletteStyle = CoverPaletteStyle.tonalSpot,
  }) {
    final themeKey = Object.hash(
      preset,
      brightness,
      pureBlack,
      customPrimary?.toARGB32(),
      customSecondary?.toARGB32(),
      customSurface?.toARGB32(),
      customBackground?.toARGB32(),
      tintSurfaces,
      paletteStyle,
    );
    final cachedTheme = _themeCache[themeKey];
    if (cachedTheme != null) return cachedTheme;

    final palette = resolvePalette(
      preset: preset,
      brightness: brightness,
      pureBlack: pureBlack,
      customPrimary: customPrimary,
      customSecondary: customSecondary,
      customSurface: customSurface,
      customBackground: customBackground,
      tintSurfaces: tintSurfaces,
      paletteStyle: paletteStyle,
    );

    if (_themeCache.length >= 48) {
      _themeCache.remove(_themeCache.keys.first);
    }
    return _themeCache[themeKey] = _build(palette, brightness: brightness);
  }

  static ThemeData _build(
    KomaColors c, {
    required Brightness brightness,
  }) {
    final isLight = brightness == Brightness.light;
    final base = isLight
        ? ThemeData.light(useMaterial3: true)
        : ThemeData.dark(useMaterial3: true);
    final scheme = isLight ? ColorScheme.light : ColorScheme.dark;
    final chipFill = isLight
        ? const Color(0x0D14161C)
        : const Color(0x1AFFFFFF);
    // Selected chips tint with the preset's primary, never with Material 3's
    // `secondaryContainer`. `ColorScheme` falls back
    // `secondaryContainer => _secondaryContainer ?? secondary`, so a bright
    // preset accent (Midnight Dusk `#FFD54F`) used to flood the selected fill
    // while `labelStyle` below pins the label to `textPrimary` (white) -
    // ~1.4:1, unreadable. `secondarySelectedColor` is the property
    // `ChoiceChip` actually resolves (choice_chip.dart); `selectedColor`
    // covers the FilterChip family.
    final chipSelectedFill = c.primary.withValues(alpha: isLight ? 0.16 : 0.24);
    final filledForeground = c.onPrimary;
    final borderColor = isLight ? lightHairline : c.surfaceHigh;

    // Poppins ships as bundled assets (assets/fonts, SIL OFL). It used to be
    // resolved by google_fonts at runtime: the first paint used the fallback
    // face, then downloaded text metrics re-laid the whole screen out.
    // Every rung comes from the shared [KomaText] scale so Material widgets
    // agree with the styles the screens ask for through `context.komaText`.
    final textTheme = buildKomaTextTheme(
      base.textTheme.apply(
        fontFamily: kKomaFontFamily,
        bodyColor: c.textPrimary,
        displayColor: c.textPrimary,
      ),
      c,
    );

    return base.copyWith(
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: KomaSharedAxisPageTransitionsBuilder(),
          TargetPlatform.iOS: KomaSharedAxisPageTransitionsBuilder(),
          TargetPlatform.windows: KomaSharedAxisPageTransitionsBuilder(),
          TargetPlatform.macOS: KomaSharedAxisPageTransitionsBuilder(),
          TargetPlatform.linux: KomaSharedAxisPageTransitionsBuilder(),
        },
      ),
      extensions: <ThemeExtension<dynamic>>[c],
      scaffoldBackgroundColor: c.background,
      colorScheme: scheme(
        primary: c.primary,
        onPrimary: c.onPrimary,
        primaryContainer: c.primary.withValues(alpha: isLight ? 0.14 : 0.22),
        onPrimaryContainer: c.textPrimary,
        secondary: c.secondary,
        onSecondary: c.onSecondary,
        secondaryContainer: c.secondary.withValues(alpha: isLight ? 0.14 : 0.22),
        onSecondaryContainer: c.textPrimary,
        error: AppColors.danger,
        onError: Colors.white,
        surface: c.surface,
        surfaceContainerLowest: c.background,
        surfaceContainerLow: c.surface,
        surfaceContainer: c.surface,
        surfaceContainerHigh: c.surfaceHigh,
        surfaceContainerHighest: c.surfaceHigh,
        onSurface: c.textPrimary,
        onSurfaceVariant: c.textMuted,
        outline: borderColor,
        outlineVariant: borderColor,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.primary,
        selectionColor: c.primary.withValues(alpha: 0.28),
        selectionHandleColor: c.primary,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: c.primary,
        linearTrackColor: c.primary.withValues(alpha: 0.18),
        circularTrackColor: c.primary.withValues(alpha: 0.18),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.primary;
          return Colors.transparent;
        }),
        checkColor: WidgetStatePropertyAll(c.onPrimary),
        side: BorderSide(color: c.textMuted, width: 1.5),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.primary;
          return c.textMuted;
        }),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: c.primary,
        foregroundColor: c.onPrimary,
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.primary,
          textStyle: KomaText.button,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: c.primary,
        unselectedLabelColor: c.textMuted,
        indicatorColor: c.primary,
        dividerColor: borderColor,
      ),
      dividerTheme: DividerThemeData(
        color: borderColor,
        thickness: 1,
        space: 1,
      ),
      iconTheme: IconThemeData(color: c.textPrimary),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.white;
          }
          return c.textMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return c.primary;
          }
          return isLight ? const Color(0xFFE4E7EE) : c.surfaceHigh;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.transparent;
          }
          return isLight ? lightHairline : const Color(0x22FFFFFF);
        }),
        trackOutlineWidth: WidgetStateProperty.resolveWith((states) {
          return states.contains(WidgetState.selected) ? 0.0 : 1.0;
        }),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 10.0,
        trackShape: const GappedSliderTrackShape(),
        thumbShape: const HandleThumbShape(),
        thumbSize: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed) ||
              states.contains(WidgetState.focused) ||
              states.contains(WidgetState.dragged)) {
            return const Size(2.0, 26.0);
          }
          return const Size(4.0, 26.0);
        }),
        trackGap: 6.0,
        tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 2.0),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14.0),
        overlayColor: Colors.transparent,
        valueIndicatorShape: const RoundedRectSliderValueIndicatorShape(),
        valueIndicatorColor: c.primary,
        valueIndicatorTextStyle: KomaText.label.copyWith(
          color: c.onPrimary,
          fontWeight: FontWeight.w700,
        ),
        activeTrackColor: c.primary,
        inactiveTrackColor: c.primary.withValues(alpha: isLight ? 0.16 : 0.22),
        thumbColor: c.primary,
        activeTickMarkColor: c.onPrimary.withValues(alpha: 0.72),
        inactiveTickMarkColor: c.primary.withValues(alpha: 0.72),
        disabledActiveTrackColor: c.textMuted.withValues(alpha: 0.35),
        disabledInactiveTrackColor: c.textMuted.withValues(alpha: 0.14),
        disabledThumbColor: c.textMuted.withValues(alpha: 0.50),
        disabledActiveTickMarkColor: c.surface.withValues(alpha: 0.60),
        disabledInactiveTickMarkColor: c.textMuted.withValues(alpha: 0.45),
      ),
      textTheme: textTheme,
      cardTheme: CardThemeData(
        color: c.surface,
        elevation: 0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: chipFill,
        selectedColor: chipSelectedFill,
        secondarySelectedColor: chipSelectedFill,
        showCheckmark: false,
        checkmarkColor: isLight ? c.primary : c.textPrimary,
        shape: const StadiumBorder(),
        side: WidgetStateBorderSide.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BorderSide(
              color: c.primary.withValues(alpha: isLight ? 0.55 : 0.65),
              width: 1,
            );
          }
          return BorderSide(
            color: isLight
                ? lightHairline
                : Colors.white.withValues(alpha: 0.08),
            width: 1,
          );
        }),
        labelStyle: textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: c.textPrimary,
        ),
      ),
      appBarTheme: base.appBarTheme.copyWith(
        backgroundColor: c.background,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: c.textPrimary,
        toolbarHeight: kKomaAppBarHeight,
      ),
      bottomNavigationBarTheme: base.bottomNavigationBarTheme.copyWith(
        backgroundColor: c.surface,
        selectedItemColor: c.primary,
        unselectedItemColor: c.textMuted,
        type: BottomNavigationBarType.fixed,
      ),
      snackBarTheme: base.snackBarTheme.copyWith(
        backgroundColor: c.surfaceHigh,
        contentTextStyle: KomaText.body.copyWith(color: c.textPrimary),
        actionTextColor: isLight
            ? c.primary
            : (c.primary == AppColors.primary
                ? const Color(0xFFB388FF)
                : c.primary.withValues(alpha: 0.85)),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.all(Radius.circular(12)),
          side: BorderSide(
            color: isLight ? lightHairline : const Color(0x14FFFFFF),
          ),
        ),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        filled: true,
        fillColor: c.surface,
        hintStyle: TextStyle(color: c.textMuted),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide(color: c.primary, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: const BorderSide(color: AppColors.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: const BorderSide(color: AppColors.danger, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: (base.filledButtonTheme.style ?? const ButtonStyle()).copyWith(
          backgroundColor: WidgetStatePropertyAll(c.primary),
          foregroundColor: WidgetStatePropertyAll(filledForeground),
          minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: 12, horizontal: 20),
          ),
          shape: const WidgetStatePropertyAll(StadiumBorder()),
          textStyle: const WidgetStatePropertyAll(KomaText.button),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: (base.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(
          foregroundColor: WidgetStatePropertyAll(c.textPrimary),
          minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
          side: WidgetStatePropertyAll(
            BorderSide(
              color: isLight
                  ? lightHairline
                  : Colors.white.withValues(alpha: 0.16),
              width: 1.2,
            ),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: 12, horizontal: 20),
          ),
          shape: const WidgetStatePropertyAll(StadiumBorder()),
          textStyle: const WidgetStatePropertyAll(KomaText.button),
        ),
      ),
    );
  }
}
