import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:koma/utils/avatar_image.dart';

Uint8List _pngBytes(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      image.setPixelRgba(
        x,
        y,
        x * 255 ~/ (width - 1),
        y * 255 ~/ (height - 1),
        128,
        255,
      );
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('buildAvatarDataUri', () {
    test('prefixes the data uri and decodes back to a jpeg', () {
      final dataUri = buildAvatarDataUri(_pngBytes(64, 48))!;
      expect(dataUri, startsWith(kAvatarDataUriPrefix));

      final bytes =
          base64Decode(dataUri.substring(kAvatarDataUriPrefix.length));
      expect(img.decodeJpg(bytes), isNotNull);
    });

    test('caps the long edge at 512 while keeping the aspect ratio',
        () async {
      // Landscape source well above the cap.
      final decoded = img.decodeImage(
        avatarBytesFromDataUri(buildAvatarDataUri(_pngBytes(900, 600)))!,
      )!;
      expect(decoded.width, 512);
      // 600 * 512 / 900 = 341.33 -> rounds to 341.
      expect(decoded.height, inInclusiveRange(340, 342));
      expect(decoded.width / decoded.height, closeTo(1.5, 0.02));

      // Portrait source above the cap.
      final portrait = img.decodeImage(
        avatarBytesFromDataUri(buildAvatarDataUri(_pngBytes(400, 800)))!,
      )!;
      expect(portrait.height, 512);
      expect(portrait.width / portrait.height, closeTo(0.5, 0.02));
    });

    test('never upscales images already under the cap', () {
      final decoded = img.decodeImage(
        avatarBytesFromDataUri(buildAvatarDataUri(_pngBytes(100, 60)))!,
      )!;
      expect(decoded.width, 100);
      expect(decoded.height, 60);
    });

    test('returns null for undecodable bytes', () {
      expect(buildAvatarDataUri(Uint8List.fromList([1, 2, 3, 4])), isNull);
    });
  });

  group('avatarBytesFromDataUri', () {
    test('round-trips an encoded avatar into displayable bytes', () {
      final bytes = avatarBytesFromDataUri(
        buildAvatarDataUri(_pngBytes(300, 200)),
      );
      expect(bytes, isNotNull);
      expect(img.decodeJpg(bytes!), isNotNull);
    });

    test('rejects missing, foreign and malformed payloads', () {
      expect(avatarBytesFromDataUri(null), isNull);
      expect(avatarBytesFromDataUri(''), isNull);
      expect(avatarBytesFromDataUri('https://example.com/a.jpg'), isNull);
      expect(
        avatarBytesFromDataUri('$kAvatarDataUriPrefix@@not-base64@@'),
        isNull,
      );
    });
  });
}
