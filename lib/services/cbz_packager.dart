import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

/// Standard `ComicInfo.xml` metadata fields supported by Mihon, Komga, and Kavita.
class ComicInfoMetadata {
  const ComicInfoMetadata({
    required this.series,
    this.title,
    this.number,
    this.summary,
    this.writer,
    this.penciller,
    this.genres = const [],
    this.pageCount,
    this.web,
  });

  final String series;
  final String? title;
  final String? number;
  final String? summary;
  final String? writer;
  final String? penciller;
  final List<String> genres;
  final int? pageCount;
  final String? web;
}

/// Packages chapter image files into portable `.cbz` archives with
/// `ComicInfo.xml` metadata, and extracts image pages from `.cbz` / `.zip`
/// archives safely (with zip-slip path traversal protection).
class CbzPackager {
  CbzPackager._();

  static const Set<String> imageExtensions = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.avif',
  };

  static bool isImageFileName(String name) {
    final lower = name.toLowerCase();
    if (lower.startsWith('__macosx/') || p.basename(lower).startsWith('.')) {
      return false;
    }
    return imageExtensions.contains(p.extension(lower));
  }

  /// Generates a valid `ComicInfo.xml` document for [meta].
  static String buildComicInfoXml(ComicInfoMetadata meta) {
    final buf = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="utf-8"?>')
      ..writeln('<ComicInfo xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
          'xmlns:xsd="http://www.w3.org/2001/XMLSchema">')
      ..writeln('  <Series>${_escapeXml(meta.series)}</Series>');
    if (meta.title != null && meta.title!.isNotEmpty) {
      buf.writeln('  <Title>${_escapeXml(meta.title!)}</Title>');
    }
    if (meta.number != null && meta.number!.isNotEmpty) {
      buf.writeln('  <Number>${_escapeXml(meta.number!)}</Number>');
    }
    if (meta.summary != null && meta.summary!.isNotEmpty) {
      buf.writeln('  <Summary>${_escapeXml(meta.summary!)}</Summary>');
    }
    if (meta.writer != null && meta.writer!.isNotEmpty) {
      buf.writeln('  <Writer>${_escapeXml(meta.writer!)}</Writer>');
    }
    if (meta.penciller != null && meta.penciller!.isNotEmpty) {
      buf.writeln('  <Penciller>${_escapeXml(meta.penciller!)}</Penciller>');
    }
    if (meta.genres.isNotEmpty) {
      buf.writeln('  <Genre>${_escapeXml(meta.genres.join(', '))}</Genre>');
    }
    if (meta.pageCount != null && meta.pageCount! > 0) {
      buf.writeln('  <PageCount>${meta.pageCount}</PageCount>');
    }
    if (meta.web != null && meta.web!.isNotEmpty) {
      buf.writeln('  <Web>${_escapeXml(meta.web!)}</Web>');
    }
    buf.writeln('</ComicInfo>');
    return buf.toString();
  }

  /// Packages [pageFiles] (in reading order) and optional [metadata] into
  /// [outputCbz] on a worker isolate so UI frames stay smooth.
  static Future<File> packageChapterAsCbz({
    required List<File> pageFiles,
    required File outputCbz,
    ComicInfoMetadata? metadata,
  }) async {
    final pagePaths = [for (final f in pageFiles) f.path];
    final xml = metadata != null ? buildComicInfoXml(metadata) : null;
    final outPath = outputCbz.path;

    await Isolate.run(() {
      final out = File(outPath);
      out.parent.createSync(recursive: true);

      final encoder = ZipFileEncoder()
        ..create(outPath, level: ZipFileEncoder.store);
      try {
        if (xml != null) {
          final xmlBytes = utf8.encode(xml);
          encoder.addArchiveFile(
            ArchiveFile.noCompress('ComicInfo.xml', xmlBytes.length, xmlBytes),
          );
        }
        final padWidth = pagePaths.length.toString().length.clamp(3, 6);
        for (var i = 0; i < pagePaths.length; i++) {
          final file = File(pagePaths[i]);
          if (!file.existsSync()) continue;
          final ext = p.extension(file.path).isEmpty
              ? '.jpg'
              : p.extension(file.path);
          final entryName = '${(i + 1).toString().padLeft(padWidth, '0')}$ext';
          // Stream each already-compressed image directly to disk in STORE
          // mode so peak RAM stays flat (~1 page) even on long webtoons.
          encoder.addFileSync(file, entryName, ZipFileEncoder.store);
        }
      } finally {
        encoder.closeSync();
      }
    });

    return outputCbz;
  }

  /// Extracts all image pages from [cbzFile] into [destinationDir] in natural
  /// filename order and returns the extracted [File] paths.
  static Future<List<String>> extractCbzPages({
    required File cbzFile,
    required Directory destinationDir,
  }) async {
    final cbzPath = cbzFile.path;
    final destPath = destinationDir.path;

    return Isolate.run(() {
      final input = InputFileStream(cbzPath);
      try {
        final archive = ZipDecoder().decodeStream(input);
        final imageFiles = archive.files
            .where((f) => f.isFile && isImageFileName(f.name))
            .toList()
          ..sort((a, b) => compareNatural(a.name, b.name));

        final dest = Directory(destPath)..createSync(recursive: true);
        final extracted = <String>[];
        final padWidth = imageFiles.length.toString().length.clamp(3, 6);

        for (var i = 0; i < imageFiles.length; i++) {
          final entry = imageFiles[i];
          final ext = p.extension(entry.name).toLowerCase();
          // Flatten into safe sequential filenames to eliminate zip-slip risk.
          final safeName = '${(i + 1).toString().padLeft(padWidth, '0')}$ext';
          final outFile = File(p.join(dest.path, safeName));
          final output = OutputFileStream(outFile.path);
          try {
            entry.writeContent(output, freeMemory: true);
          } finally {
            output.closeSync();
          }
          extracted.add(outFile.path);
        }
        return extracted;
      } finally {
        input.closeSync();
      }
    });
  }

  /// Natural alphanumeric comparator (`ch2` < `ch10`, `02.jpg` < `10.jpg`).
  static int compareNatural(String a, String b) {
    final regex = RegExp(r'(\d+|\D+)');
    final aParts = regex.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final bParts = regex.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    final len = aParts.length < bParts.length ? aParts.length : bParts.length;
    for (var i = 0; i < len; i++) {
      final aNum = int.tryParse(aParts[i]);
      final bNum = int.tryParse(bParts[i]);
      final cmp = (aNum != null && bNum != null)
          ? aNum.compareTo(bNum)
          : aParts[i].compareTo(bParts[i]);
      if (cmp != 0) return cmp;
    }
    return aParts.length.compareTo(bParts.length);
  }

  static String _escapeXml(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
