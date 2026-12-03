import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Image cache headroom can be configured to 256MB', () {
    PaintingBinding.instance.imageCache.maximumSizeBytes = 256 << 20;
    PaintingBinding.instance.imageCache.maximumSize = 300;
    expect(PaintingBinding.instance.imageCache.maximumSizeBytes, 256 << 20);
    expect(PaintingBinding.instance.imageCache.maximumSize, 300);
  });
}
