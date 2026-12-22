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
  static const pureBlackKey = 'pure_black_dark_mode';
  static const dateFormatKey = 'date_format';
  static const komaExpressionsKey = 'koma_expressions_enabled';
  static const dynamicCoverThemeKey = 'dynamic_cover_theme';
  static const coverPaletteStyleKey = 'cover_palette_style';

  late final Future<void> _ready;

  ThemeModeOption _mode = ThemeModeOption.system;
  AppThemePreset _preset = AppThemePreset.defaultViolet;
  Color _customPrimary = AppColors.primary;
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
