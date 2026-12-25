import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/appearance_settings.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/theme/cover_theme_service.dart';

/// Legacy enum kept for backwards compatibility with tests and callers.
enum AppThemeOption { system, pureDark, light, mattBlack }

extension AppThemeOptionLabel on AppThemeOption {
  String get label => switch (this) {
        AppThemeOption.system => 'System',
        AppThemeOption.pureDark => 'Dark',
        AppThemeOption.light => 'Light',
        AppThemeOption.mattBlack => 'Amoled Black',
      };
}

/// Loads and persists appearance preferences: theme mode, color scheme preset,
/// OLED pure-black canvas, and date formatting.
class ThemeProvider extends ChangeNotifier {
  ThemeProvider() {
    _ready = _readStoredTheme();
  }

  static const legacyThemePreferenceKey = 'app_theme';
  static const themePreferenceKey = legacyThemePreferenceKey;
  static const themeModeKey = 'theme_mode';
  static const themePresetKey = 'theme_preset';
  static const customPrimaryColorKey = 'custom_primary_color';
  static const customSecondaryColorKey = 'custom_secondary_color';
  static const customSurfaceColorKey = 'custom_surface_color';
  static const customBackgroundColorKey = 'custom_background_color';
  static const tintSurfacesKey = 'tint_ui_surfaces';
  static const customPaletteStyleKey = 'custom_palette_style';
  static const fontSizeKey = 'app_font_size';
  static const pureBlackKey = 'pure_black_dark_mode';
  static const dateFormatKey = 'date_format';
  static const komaExpressionsKey = 'koma_expressions_enabled';
  static const dynamicCoverThemeKey = 'dynamic_cover_theme';
  static const coverPaletteStyleKey = 'cover_palette_style';

  late final Future<void> _ready;

  ThemeModeOption _mode = ThemeModeOption.system;
  AppThemePreset _preset = AppThemePreset.defaultViolet;
  Color _customPrimary = AppColors.primary;
  Color? _customSecondary;
  Color? _customSurface;
  Color? _customBackground;
  bool _tintSurfaces = false;
  CoverPaletteStyle _customPaletteStyle = CoverPaletteStyle.tonalSpot;
  AppFontSize _fontSize = AppFontSize.system;
  bool _pureBlack = false;
  AppDateFormat _dateFormat = AppDateFormat.relative;
  bool _komaExpressions = true;
  bool _dynamicCoverTheme = false;
  CoverPaletteStyle _coverPaletteStyle = CoverPaletteStyle.tonalSpot;

  /// Current theme mode (system, light, or dark).
  ThemeModeOption get mode => _mode;

  /// Current color scheme preset (Default, Catppuccin, Nord, Custom, etc.).
  AppThemePreset get preset => _preset;

  /// Stored user-chosen custom primary accent color.
  Color get customPrimary => _customPrimary;

  /// Optional user-chosen custom secondary accent color.
  Color? get customSecondary => _customSecondary;

  /// Optional user-chosen custom card/navigation surface color.
  Color? get customSurface => _customSurface;

  /// Optional user-chosen custom canvas background color.
  Color? get customBackground => _customBackground;

  /// Whether cards, sheets, and canvas pick up subtle accent tinting.
  bool get tintSurfaces => _tintSurfaces;

  /// Harmony variant used when deriving colors from [customPrimary] or tinting.
  CoverPaletteStyle get customPaletteStyle => _customPaletteStyle;

  /// Selected app-wide font size preset.
  AppFontSize get fontSize => _fontSize;

  /// Grouped custom color overrides.
  CustomThemeColors get customColors => CustomThemeColors(
        primary: _customPrimary,
        secondary: _customSecondary,
        surface: _customSurface,
        background: _customBackground,
      );

  /// True when any role beyond primary accent has an explicit custom override.
  bool get hasCustomElementOverrides =>
      _customSecondary != null ||
      _customSurface != null ||
      _customBackground != null;

  /// Resolved primary accent color for the currently active preset.
  Color get activePrimary =>
      _preset == AppThemePreset.custom ? _customPrimary : _preset.primary;

  /// Whether OLED true black (#000000) canvas is used in dark mode.
  bool get pureBlack => _pureBlack;

  /// Current display date formatting preference.
  AppDateFormat get dateFormat => _dateFormat;

  /// Whether Koma's expression artwork is shown in the reader and Updates.
  bool get komaExpressionsEnabled => _komaExpressions;

  /// Whether Detail and Reader screens tint themselves from the manga cover.
  bool get dynamicCoverTheme => _dynamicCoverTheme;

  /// Palette variant used when [dynamicCoverTheme] is enabled.
  CoverPaletteStyle get coverPaletteStyle => _coverPaletteStyle;

  /// Legacy option getter mapping current mode and amoled state.
  AppThemeOption get option {
    if (_mode == ThemeModeOption.system) return AppThemeOption.system;
    if (_mode == ThemeModeOption.light) return AppThemeOption.light;
    return _pureBlack ? AppThemeOption.mattBlack : AppThemeOption.pureDark;
  }

  /// Await once at startup so the first frame uses stored preferences.
  Future<void> load() => _ready;

  /// Translates [mode] to Flutter's native [ThemeMode].
  ThemeMode get themeMode => switch (_mode) {
        ThemeModeOption.system => ThemeMode.system,
        ThemeModeOption.light => ThemeMode.light,
        ThemeModeOption.dark => ThemeMode.dark,
      };

  /// Updates and persists the [ThemeModeOption].
  Future<void> setMode(ThemeModeOption mode) async {
    await _ready;
    if (mode == _mode) return;
    _mode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(themeModeKey, mode.name);
  }

  /// Updates and persists the [AppThemePreset].
  Future<void> setPreset(AppThemePreset preset) async {
    await _ready;
    if (preset == _preset) return;
    _preset = preset;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(themePresetKey, preset.name);
  }

  /// Saves a user-chosen custom primary accent color and activates [AppThemePreset.custom].
  Future<void> setCustomPrimary(Color color) async {
    await _ready;
    final opaque = color.withValues(alpha: 1.0);
    if (_preset == AppThemePreset.custom &&
        _customPrimary.toARGB32() == opaque.toARGB32()) {
      return;
    }
    _customPrimary = opaque;
    _preset = AppThemePreset.custom;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(customPrimaryColorKey, opaque.toARGB32());
    await prefs.setString(themePresetKey, AppThemePreset.custom.name);
  }

  /// Saves custom per-role theme colors and activates [AppThemePreset.custom].
  /// Passing `null` for an optional role clears it back to automatic derivation.
  Future<void> setCustomTheme({
    required Color primary,
    Color? secondary,
    Color? surface,
    Color? background,
    bool? tintSurfaces,
    CoverPaletteStyle? paletteStyle,
  }) async {
    await _ready;
    final opaquePrimary = primary.withValues(alpha: 1.0);
    final opaqueSecondary = secondary?.withValues(alpha: 1.0);
    final opaqueSurface = surface?.withValues(alpha: 1.0);
    final opaqueBackground = background?.withValues(alpha: 1.0);
    final nextTint = tintSurfaces ?? _tintSurfaces;
    final nextStyle = paletteStyle ?? _customPaletteStyle;
    final changed = _preset != AppThemePreset.custom ||
        _customPrimary.toARGB32() != opaquePrimary.toARGB32() ||
        _customSecondary?.toARGB32() != opaqueSecondary?.toARGB32() ||
        _customSurface?.toARGB32() != opaqueSurface?.toARGB32() ||
        _customBackground?.toARGB32() != opaqueBackground?.toARGB32() ||
        _tintSurfaces != nextTint ||
        _customPaletteStyle != nextStyle;
    if (!changed) return;

    _customPrimary = opaquePrimary;
    _customSecondary = opaqueSecondary;
    _customSurface = opaqueSurface;
    _customBackground = opaqueBackground;
    _tintSurfaces = nextTint;
    _customPaletteStyle = nextStyle;
    _preset = AppThemePreset.custom;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(themePresetKey, AppThemePreset.custom.name);
    await prefs.setInt(customPrimaryColorKey, opaquePrimary.toARGB32());
    if (opaqueSecondary != null) {
      await prefs.setInt(customSecondaryColorKey, opaqueSecondary.toARGB32());
    } else {
      await prefs.remove(customSecondaryColorKey);
    }
    if (opaqueSurface != null) {
      await prefs.setInt(customSurfaceColorKey, opaqueSurface.toARGB32());
    } else {
      await prefs.remove(customSurfaceColorKey);
    }
    if (opaqueBackground != null) {
      await prefs.setInt(customBackgroundColorKey, opaqueBackground.toARGB32());
    } else {
      await prefs.remove(customBackgroundColorKey);
    }
    await prefs.setBool(tintSurfacesKey, nextTint);
    await prefs.setString(customPaletteStyleKey, nextStyle.name);
  }

  /// Updates and persists whether UI surfaces adopt subtle accent tinting.
  Future<void> setTintSurfaces(bool enabled) async {
    await _ready;
    if (enabled == _tintSurfaces) return;
    _tintSurfaces = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(tintSurfacesKey, enabled);
  }

  /// Updates and persists the [CoverPaletteStyle] used for custom color harmony.
  Future<void> setCustomPaletteStyle(CoverPaletteStyle style) async {
    await _ready;
    if (style == _customPaletteStyle) return;
    _customPaletteStyle = style;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(customPaletteStyleKey, style.name);
  }

  /// Updates and persists the app-wide [AppFontSize].
  Future<void> setFontSize(AppFontSize size) async {
    await _ready;
    if (size == _fontSize) return;
    _fontSize = size;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(fontSizeKey, size.name);
  }

  /// Updates and persists the OLED [pureBlack] setting.
  Future<void> setPureBlack(bool pureBlack) async {
    await _ready;
    if (pureBlack == _pureBlack) return;
    _pureBlack = pureBlack;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(pureBlackKey, pureBlack);
  }

  /// Updates and persists whether Koma expression artwork is shown.
  Future<void> setKomaExpressionsEnabled(bool enabled) async {
    await _ready;
    if (enabled == _komaExpressions) return;
    _komaExpressions = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(komaExpressionsKey, enabled);
  }

  /// Updates and persists whether Detail & Reader derive colors from cover art.
  Future<void> setDynamicCoverTheme(bool enabled) async {
    await _ready;
    if (enabled == _dynamicCoverTheme) return;
    _dynamicCoverTheme = enabled;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(dynamicCoverThemeKey, enabled);
  }

  /// Updates and persists the [CoverPaletteStyle] for dynamic cover themes.
  Future<void> setCoverPaletteStyle(CoverPaletteStyle style) async {
    await _ready;
    if (style == _coverPaletteStyle) return;
    _coverPaletteStyle = style;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(coverPaletteStyleKey, style.name);
  }

  /// Updates and persists the [AppDateFormat].
  Future<void> setDateFormat(AppDateFormat dateFormat) async {
    await _ready;
    if (dateFormat == _dateFormat) return;
    _dateFormat = dateFormat;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(dateFormatKey, dateFormat.name);
  }

  /// Backwards-compatible selection method for legacy callers.
  Future<void> select(AppThemeOption option) async {
    switch (option) {
      case AppThemeOption.system:
        _mode = ThemeModeOption.system;
        break;
      case AppThemeOption.light:
        _mode = ThemeModeOption.light;
        break;
      case AppThemeOption.pureDark:
        _mode = ThemeModeOption.dark;
        _pureBlack = false;
        break;
      case AppThemeOption.mattBlack:
        _mode = ThemeModeOption.dark;
        _pureBlack = true;
        break;
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(themePreferenceKey, option.name);
    await prefs.setString(themeModeKey, _mode.name);
    await prefs.setBool(pureBlackKey, _pureBlack);
  }

  Future<void> _readStoredTheme() async {
    final prefs = await SharedPreferences.getInstance();

    final storedMode = prefs.getString(themeModeKey);
    final storedPreset = prefs.getString(themePresetKey);
    final storedCustomColor = prefs.getInt(customPrimaryColorKey);
    final storedCustomSecondary = prefs.getInt(customSecondaryColorKey);
    final storedCustomSurface = prefs.getInt(customSurfaceColorKey);
    final storedCustomBackground = prefs.getInt(customBackgroundColorKey);
    final storedTintSurfaces = prefs.getBool(tintSurfacesKey);
    final storedCustomPaletteStyle = prefs.getString(customPaletteStyleKey);
    final storedFontSize = prefs.getString(fontSizeKey);
    final storedPureBlack = prefs.getBool(pureBlackKey);
    final storedDateFormat = prefs.getString(dateFormatKey);
    final storedKomaExpressions = prefs.getBool(komaExpressionsKey);
    final storedDynamicCover = prefs.getBool(dynamicCoverThemeKey);
    final storedPaletteStyle = prefs.getString(coverPaletteStyleKey);

    // Read new keys if available
    if (storedMode != null) {
      for (final candidate in ThemeModeOption.values) {
        if (candidate.name == storedMode) {
          _mode = candidate;
          break;
        }
      }
    } else {
      // Migrate from legacy app_theme if available
      final legacy = prefs.getString(legacyThemePreferenceKey);
      if (legacy != null) {
        if (legacy == 'system') {
          _mode = ThemeModeOption.system;
          _pureBlack = false;
        } else if (legacy == 'light') {
          _mode = ThemeModeOption.light;
          _pureBlack = false;
        } else if (legacy == 'pureDark') {
          _mode = ThemeModeOption.dark;
          _pureBlack = false;
        } else if (legacy == 'mattBlack') {
          _mode = ThemeModeOption.dark;
          _pureBlack = true;
        }
      }
    }

    if (storedCustomColor != null) {
      _customPrimary = Color(storedCustomColor).withValues(alpha: 1.0);
    }
    if (storedCustomSecondary != null) {
      _customSecondary = Color(storedCustomSecondary).withValues(alpha: 1.0);
    }
    if (storedCustomSurface != null) {
      _customSurface = Color(storedCustomSurface).withValues(alpha: 1.0);
    }
    if (storedCustomBackground != null) {
      _customBackground = Color(storedCustomBackground).withValues(alpha: 1.0);
    }
    if (storedTintSurfaces != null) {
      _tintSurfaces = storedTintSurfaces;
    }
    if (storedCustomPaletteStyle != null) {
      _customPaletteStyle = CoverPaletteStyle.fromName(storedCustomPaletteStyle);
    }
    if (storedFontSize != null) {
      _fontSize = AppFontSize.fromName(storedFontSize);
    }

    if (storedPreset != null) {
      for (final candidate in AppThemePreset.values) {
        if (candidate.name == storedPreset) {
          _preset = candidate;
          break;
        }
      }
    }

    if (storedPureBlack != null) {
      _pureBlack = storedPureBlack;
    }

    if (storedDateFormat != null) {
      for (final candidate in AppDateFormat.values) {
        if (candidate.name == storedDateFormat) {
          _dateFormat = candidate;
          break;
        }
      }
    }

    if (storedKomaExpressions != null) {
      _komaExpressions = storedKomaExpressions;
    }

    if (storedDynamicCover != null) {
      _dynamicCoverTheme = storedDynamicCover;
    }

    if (storedPaletteStyle != null) {
      _coverPaletteStyle = CoverPaletteStyle.fromName(storedPaletteStyle);
    }

    notifyListeners();
  }
}
