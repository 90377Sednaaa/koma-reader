import 'dart:io';

/// Clipboard MIME type matching a reader page URL's extension.
String readerImageMimeFor(String url) {
  final clean = url.split('?').first.toLowerCase();
  if (clean.endsWith('.png')) return 'image/png';
  if (clean.endsWith('.webp')) return 'image/webp';
  return 'image/jpeg';
}

/// Saved-page extension inferred from a URL's path (query stripped).
/// Defaults to `.jpg` — the most common page encoding.
String readerImageExtensionFor(String url) {
  final clean = url.split('?').first.toLowerCase();
  for (final ext in const ['.png', '.webp', '.gif', '.jpeg', '.bmp']) {
    if (clean.endsWith(ext)) return ext;
  }
  return '.jpg';
}

/// Gallery-friendly file basename for a saved reader page.
String readerPageFileBase(String title, int page) {
  var slug = title
      .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '')
      .toLowerCase();
  if (slug.length > 40) slug = slug.substring(0, 40);
  return 'koma-${slug.isEmpty ? 'page' : slug}-p${page + 1}';
}

/// Sniffs an image's magic bytes — scraped CDNs regularly serve PNG or WebP
/// bytes under `.jpg` URLs, and Android MediaStore indexes saved files by
/// extension, so the filename must match the actual content.
Future<String?> sniffedImageExtension(File file) async {
  RandomAccessFile raf;
  try {
    raf = await file.open();
  } catch (_) {
    return null;
  }
  try {
    final head = await raf.read(12);
    bool startsWith(List<int> magic) {
      if (head.length < magic.length) return false;
      for (var i = 0; i < magic.length; i++) {
        if ((head[i] & 0xff) != magic[i]) return false;
      }
      return true;
    }

    if (startsWith(const [0x89, 0x50, 0x4E, 0x47])) return '.png';
    if (startsWith(const [0xFF, 0xD8, 0xFF])) return '.jpg';
    if (head.length >= 12 &&
        startsWith(const [0x52, 0x49, 0x46, 0x46]) &&
        head[8] == 0x57 &&
        head[9] == 0x45 &&
        head[10] == 0x42 &&
        head[11] == 0x50) {
      return '.webp';
    }
    if (startsWith(const [0x47, 0x49, 0x46, 0x38])) return '.gif';
    return null;
  } catch (_) {
    return null;
  } finally {
    try {
      await raf.close();
    } catch (_) {}
  }
}
