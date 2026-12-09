import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/koma_expressions.dart';

void main() {
  test('reader expressions exist on disk and stay compressed', () {
    final assets = <String>[
      ...KomaExpressions.loadingAssets,
      KomaExpressions.finishedChapterAsset,
      KomaExpressions.previousChapterAsset,
      KomaExpressions.forwardDeadEndAsset,
      KomaExpressions.backwardDeadEndAsset,
    ];

    for (final path in assets) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: '$path should exist');
      expect(
        file.lengthSync(),
        lessThan(250 * 1024),
        reason: '$path should stay under 250 KB',
      );
    }
  });
}
