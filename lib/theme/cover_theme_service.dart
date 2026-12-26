import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../services/koma_image_caches.dart';
import 'app_theme.dart';

/// Material 3 dynamic palette variant applied when tinting manga details and
/// the reader from a series cover image.
enum CoverPaletteStyle {
  tonalSpot('Tonal Spot', DynamicSchemeVariant.tonalSpot),
  vibrant('Vibrant', DynamicSchemeVariant.vibrant),
  expressive('Expressive', DynamicSchemeVariant.expressive),
  fidelity('Fidelity', DynamicSchemeVariant.fidelity),
  content('Content', DynamicSchemeVariant.content),
  monochrome('Monochrome', DynamicSchemeVariant.monochrome);

  const CoverPaletteStyle(this.label, this.schemeVariant);

  final String label;
  final DynamicSchemeVariant schemeVariant;

  static CoverPaletteStyle fromName(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return CoverPaletteStyle.tonalSpot;
  }
}

/// Pure pixel-scoring seed color extractor executed safely off the UI thread.
///
/// Resizes the decoded image to at most 96px on its longest edge, scores
/// non-extreme pixels (avoiding near-black/near-white background noise) by
/// saturation and pleasant mid-luminance, and falls back to the average color
/// when a cover is nearly monochrome. Returns an ARGB `0xFFRRGGBB` int, or
/// `null` if [bytes] cannot be decoded.
int? extractSeedColorFromBytes(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  final decoded = img.decodeImage(bytes);
  if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
    return null;
  }
  final longest = decoded.width > decoded.height ? decoded.width : decoded.height;
  final sample = longest > 96
      ? (decoded.width >= decoded.height
          ? img.copyResize(decoded, width: 96)
          : img.copyResize(decoded, height: 96))
      : decoded;

  double bestScore = -1;
  int? bestArgb;
  var rSum = 0.0;
  var gSum = 0.0;
  var bSum = 0.0;
  var count = 0;

  for (final pixel in sample) {
    final r = pixel.r.toInt().clamp(0, 255);
    final g = pixel.g.toInt().clamp(0, 255);
    final b = pixel.b.toInt().clamp(0, 255);
    final a = pixel.a.toInt().clamp(0, 255);
    if (a < 180) continue;

    rSum += r;
    gSum += g;
    bSum += b;
    count++;

    final rn = r / 255.0;
    final gn = g / 255.0;
    final bn = b / 255.0;
    final maxC = rn > gn ? (rn > bn ? rn : bn) : (gn > bn ? gn : bn);
    final minC = rn < gn ? (rn < bn ? rn : bn) : (gn < bn ? gn : bn);
    final delta = maxC - minC;
    final lightness = (maxC + minC) * 0.5;
    if (lightness < 0.12 || lightness > 0.9) continue;
    final sat = delta <= 0.001
        ? 0.0
        : delta / (1.0 - (2.0 * lightness - 1.0).abs());
    final lumScore = 1.0 - ((lightness - 0.5).abs() * 2.0);
    final score = sat * 0.72 + lumScore * 0.28;
    if (score > bestScore && sat > 0.15) {
      bestScore = score;
      bestArgb = 0xFF000000 | (r << 16) | (g << 8) | b;
    }
  }

  if (bestArgb != null) return bestArgb;
  if (count == 0) return null;
  final ar = (rSum / count).round().clamp(0, 255);
  final ag = (gSum / count).round().clamp(0, 255);
  final ab = (bSum / count).round().clamp(0, 255);
  return 0xFF000000 | (ar << 16) | (ag << 8) | ab;
}

/// LRU-cached cover seed extractor used by [CoverThemeScope].
class CoverThemeService {
  CoverThemeService({this.maxEntries = 128});

  static final CoverThemeService instance = CoverThemeService();

  final int maxEntries;
  final LinkedHashMap<String, Color> _cache = LinkedHashMap<String, Color>();

  Color? peek(String key) {
    final hit = _cache.remove(key);
    if (hit != null) {
      _cache[key] = hit;
    }
    return hit;
  }

  void put(String key, Color color) {
    if (key.isEmpty) return;
    _cache.remove(key);
    _cache[key] = color;
    while (_cache.length > maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  Future<Color?> extractSeedColor(String cacheKey, Uint8List bytes) async {
    final cached = peek(cacheKey);
    if (cached != null) return cached;
    final argb = await Isolate.run(() => extractSeedColorFromBytes(bytes));
    if (argb == null) return null;
    final color = Color(argb);
    put(cacheKey, color);
    return color;
  }

  void clear() => _cache.clear();
}

/// Derives a cover-tinted [ThemeData] preserving Koma's typography, switch
/// styling, and AMOLED pure-black background preference.
ThemeData buildCoverThemedData(
  ThemeData base,
  Color seedColor, {
  required CoverPaletteStyle style,
  bool pureBlack = false,
}) {
  final scheme = ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: base.brightness,
    dynamicSchemeVariant: style.schemeVariant,
  );
  final existingKoma = base.extension<KomaColors>();
  final isDark = base.brightness == Brightness.dark;
  final background = pureBlack && isDark
      ? const Color(0xFF000000)
      : Color.alphaBlend(
          scheme.primary.withValues(alpha: isDark ? 0.035 : 0.025),
          existingKoma?.background ?? scheme.surface,
        );
  final surface = pureBlack && isDark
      ? const Color(0xFF0A0A0D)
      : Color.alphaBlend(
          scheme.primary.withValues(alpha: isDark ? 0.06 : 0.04),
          existingKoma?.surface ?? scheme.surfaceContainerLow,
        );
  final surfaceHigh = pureBlack && isDark
      ? const Color(0xFF141418)
      : Color.alphaBlend(
          scheme.primary.withValues(alpha: isDark ? 0.09 : 0.06),
          existingKoma?.surfaceHigh ?? scheme.surfaceContainerHigh,
        );
  final nextKoma = KomaColors(
    primary: scheme.primary,
    secondary: scheme.secondary,
    background: background,
    surface: surface,
    surfaceHigh: surfaceHigh,
    textPrimary: existingKoma?.textPrimary ?? scheme.onSurface,
    textMuted: existingKoma?.textMuted ?? scheme.onSurfaceVariant,
  );
  final extensions = [
    ...base.extensions.values.where((ext) => ext is! KomaColors),
    nextKoma,
  ];
  return base.copyWith(
    colorScheme: scheme.copyWith(
      surface: surface,
      onSurface: nextKoma.textPrimary,
      onSurfaceVariant: nextKoma.textMuted,
    ),
    scaffoldBackgroundColor: background,
    extensions: extensions,
  );
}

/// Optional animated cover-color theme wrapper. Zero-cost passthrough when
/// [enabled] is false or [coverUrl] is empty.
class CoverThemeScope extends StatefulWidget {
  const CoverThemeScope({
    super.key,
    required this.coverUrl,
    required this.cacheKey,
    required this.enabled,
    required this.style,
    this.pureBlack = false,
    required this.child,
  });

  final String coverUrl;
  final String cacheKey;
  final bool enabled;
  final CoverPaletteStyle style;
  final bool pureBlack;
  final Widget child;

  @override
  State<CoverThemeScope> createState() => _CoverThemeScopeState();
}

class _CoverThemeScopeState extends State<CoverThemeScope> {
  Color? _seed;
  String? _resolvedKey;

  @override
  void initState() {
    super.initState();
    _syncSeed();
  }

  @override
  void didUpdateWidget(CoverThemeScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.coverUrl != widget.coverUrl ||
        oldWidget.cacheKey != widget.cacheKey) {
      _syncSeed();
    }
  }

  void _syncSeed() {
    if (!widget.enabled || widget.coverUrl.trim().isEmpty) {
      _seed = null;
      _resolvedKey = null;
      return;
    }
    final key = widget.cacheKey.isNotEmpty ? widget.cacheKey : widget.coverUrl;
    if (_resolvedKey == key && _seed != null) return;
    final cached = CoverThemeService.instance.peek(key);
    if (cached != null) {
      _seed = cached;
      _resolvedKey = key;
      return;
    }
    _resolvedKey = key;
    unawaited(_loadSeed(key, widget.coverUrl.trim()));
  }

  Future<void> _loadSeed(String key, String url) async {
    try {
      final info = await KomaImageCaches.covers.getFileFromCache(url);
      if (info == null || !info.file.existsSync()) return;
      final bytes = await info.file.readAsBytes();
      final color = await CoverThemeService.instance.extractSeedColor(key, bytes);
      if (!mounted || _resolvedKey != key || color == null) return;
      setState(() => _seed = color);
    } catch (_) {
      // Headless tests or uncached covers simply stay on the global app theme.
    }
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final effectiveTheme = (!widget.enabled || _seed == null)
        ? baseTheme
        : buildCoverThemedData(
            baseTheme,
            _seed!,
            style: widget.style,
            pureBlack: widget.pureBlack,
          );
    // Keep AnimatedTheme unconditionally in the widget tree so resolving `_seed`
    // asynchronously never changes tree depth or remounts `widget.child`
    // (which previously caused a full-screen blink after Title Details loaded).
    return AnimatedTheme(
      data: effectiveTheme,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      child: widget.child,
    );
  }
}
