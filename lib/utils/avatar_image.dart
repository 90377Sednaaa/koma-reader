import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Prefix stored in front of every encoded avatar so consumers can tell a
/// Koma photo apart from any future string fields in the users document.
const String kAvatarDataUriPrefix = 'data:image/jpeg;base64,';

const int _maxDimension = 512;
const int _jpegQuality = 80;

/// Downscales [bytes] to at most 512 px on the long edge (aspect kept,
/// never upscaled), re-encodes as JPEG q80 and returns the base64 data URI
/// ready for Firestore storage. Returns null when [bytes] is not a
/// decodable image.
String? buildAvatarDataUri(Uint8List bytes) {
  final img.Image? decoded;
  try {
    // Some format probes in package:image throw on short/garbage input
    // instead of reporting an unsupported format.
    decoded = img.decodeImage(bytes);
  } catch (_) {
    return null;
  }
  if (decoded == null) return null;
  return '$kAvatarDataUriPrefix${base64Encode(encodeAvatarJpeg(decoded))}';
}

/// Pure encode half of [buildAvatarDataUri] - exposed for tests.
Uint8List encodeAvatarJpeg(img.Image image) {
  var work = image;
  final longest = work.width >= work.height ? work.width : work.height;
  if (longest > _maxDimension) {
    work = work.width >= work.height
        ? img.copyResize(work, width: _maxDimension)
        : img.copyResize(work, height: _maxDimension);
  }
  return Uint8List.fromList(img.encodeJpg(work, quality: _jpegQuality));
}

/// Reverses [buildAvatarDataUri] into raw JPEG bytes for on-device display.
/// Returns null for missing, malformed or foreign-prefixed values.
Uint8List? avatarBytesFromDataUri(String? dataUri) {
  if (dataUri == null || !dataUri.startsWith(kAvatarDataUriPrefix)) {
    return null;
  }
  try {
    final bytes = base64Decode(dataUri.substring(kAvatarDataUriPrefix.length));
    return bytes.isEmpty ? null : bytes;
  } on FormatException {
    return null;
  }
}
