import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../providers/theme_provider.dart';

/// Central registry for Koma's static expression artwork.
///
/// Every asset is a 640 px WebP so the reader and Updates surfaces decode a
/// small bitmap instead of a multi-megabyte PNG. Expressions are deliberately
/// static: no breathing, scale, or opacity animation is applied to them.
class KomaExpressions {
  KomaExpressions._();

  /// Expressions shown while a chapter or the Updates sweep is loading.
  static const List<String> loadingAssets = <String>[
    'assets/reader/loading_expression_1.webp',
    'assets/reader/loading_expression_2.webp',
    'assets/reader/loading_expression_3.webp',
  ];

  /// Shown on the "FINISHED / Next: ..." tile at the end of a chapter.
  static const String finishedChapterAsset =
      'assets/reader/finishing_chapter.webp';

  /// Shown on the "PREVIOUS" tile when swiping back a chapter.
  static const String previousChapterAsset =
      'assets/reader/previous_chapter.webp';

  /// Shown when the series has no further chapters.
  static const String forwardDeadEndAsset = 'assets/reader/ending_page_2.webp';

  /// Shown when the reader is already at the first chapter.
  static const String backwardDeadEndAsset = 'assets/reader/starting_page.webp';

  /// Assets the reader primes before its first edge transition.
  static const List<String> transitionAssets = <String>[
    finishedChapterAsset,
    previousChapterAsset,
    forwardDeadEndAsset,
    backwardDeadEndAsset,
  ];

  static final Random _random = Random();

  /// Picks one of the three loading expressions.
  static String randomLoadingAsset() =>
      loadingAssets[_random.nextInt(loadingAssets.length)];

  /// Whether the user allows Koma expression artwork.
  ///
  /// Defaults to `true` when no [ThemeProvider] is in scope, so standalone
  /// previews and widget tests keep showing the artwork.
  static bool enabled(BuildContext context) =>
      context.watch<ThemeProvider?>()?.komaExpressionsEnabled ?? true;

  /// Non-listening variant of [enabled] for one-shot setup hooks such as
  /// `didChangeDependencies` so the whole screen does not subscribe to
  /// unrelated [ThemeProvider] updates.
  static bool enabledRead(BuildContext context) =>
      context.read<ThemeProvider?>()?.komaExpressionsEnabled ?? true;
}
