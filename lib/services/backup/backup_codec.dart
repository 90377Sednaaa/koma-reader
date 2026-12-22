// lib/services/backup/backup_codec.dart
//
// Protobuf wire codec for the Mihon-compatible .tachibk backup container.
// Encoding follows Mihon's BackupSerializer schema for the fields Koma
// preserves; unknown/extra fields (including Mihon-only ones) are tolerated
// on decode. The Koma-specific payload travels as a plain JSON string on
// field 50 so Mihon simply ignores it.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'backup_model.dart';

class BackupFormatException implements Exception {
  const BackupFormatException(this.message);
  final String message;
  @override
  String toString() => 'BackupFormatException: $message';
}

List<int> gzipBackup(List<int> plain) => gzip.encode(plain);

class _ProtoWriter {
  final BytesBuilder _b = BytesBuilder(copy: false);

  void _varint(int v) {
    var value = v;
    // Unsigned shift: protobuf varints encode the two's-complement 64-bit
    // value, so a negative int must terminate as the canonical 10-byte form
    // instead of sign-propagating forever under the arithmetic `>>`.
    while (value < 0 || value >= 0x80) {
      _b.addByte((value & 0x7f) | 0x80);
      value = value >>> 7;
    }
    _b.addByte(value);
  }

  void _tag(int field, int wireType) => _varint((field << 3) | wireType);

  void intField(int field, int value) {
    _tag(field, 0);
    _varint(value);
  }

  void boolField(int field, bool value) => intField(field, value ? 1 : 0);

  void bytesField(int field, List<int> value) {
    _tag(field, 2);
    _varint(value.length);
    _b.add(value);
  }

  void stringField(int field, String value) => bytesField(field, utf8.encode(value));

  /// Fixed 32-bit IEEE-754 float, wire type 5. Mihon encodes
  /// `BackupChapter.chapterNumber` this way.
  void floatField(int field, double value) {
    _tag(field, 5);
    final data = ByteData(4)..setFloat32(0, value, Endian.little);
    _b.add(data.buffer.asUint8List());
  }

  List<int> take() => _b.takeBytes();
}

class _ProtoField {
  const _ProtoField(this.number, this.wireType, this.varint, this.bytes);
  final int number;
  final int wireType;
  final int varint;
  final List<int> bytes;
}

class _ProtoReader {
  _ProtoReader(this.data);

  final List<int> data;
  int _i = 0;

  int _readVarint() {
    var result = 0;
    var shift = 0;
    while (true) {
      if (_i >= data.length) {
        throw const BackupFormatException('truncated varint');
      }
      final b = data[_i++];
      result |= (b & 0x7f) << shift;
      if (b < 0x80) return result;
      shift += 7;
      if (shift > 63) throw const BackupFormatException('varint too long');
    }
  }

  List<_ProtoField> readAll() {
    final out = <_ProtoField>[];
    while (_i < data.length) {
      final tag = _readVarint();
      final number = tag >> 3;
      final wireType = tag & 7;
      if (number == 0) throw const BackupFormatException('field number 0');
      switch (wireType) {
        case 0:
          out.add(_ProtoField(number, 0, _readVarint(), const []));
        case 1:
          final start = _i;
          _i += 8;
          if (_i > data.length) throw const BackupFormatException('truncated fixed64');
          out.add(_ProtoField(number, 1, 0, data.sublist(start, _i)));
        case 2:
          final len = _readVarint();
          // Overflow-safe bounds check: `_i + len` could wrap for hostile
          // varints, and a wrapped/negative len must stay a format error
          // (never a raw RangeError escaping to the caller).
          if (len < 0 || len > data.length - _i) {
            throw const BackupFormatException('truncated length-delimited field');
          }
          out.add(_ProtoField(number, 2, 0, data.sublist(_i, _i + len)));
          _i += len;
        case 5:
          final start = _i;
          _i += 4;
          if (_i > data.length) throw const BackupFormatException('truncated fixed32');
          out.add(_ProtoField(number, 5, 0, data.sublist(start, _i)));
        default:
          throw BackupFormatException('unsupported wire type $wireType');
      }
    }
    return out;
  }
}

int? _singleInt(List<_ProtoField> fields, int number) {
  for (final f in fields) {
    if (f.number == number && f.wireType == 0) return f.varint;
  }
  return null;
}

double? _singleFloat(List<_ProtoField> fields, int number) {
  for (final f in fields) {
    if (f.number != number || f.wireType != 5 || f.bytes.length != 4) continue;
    final data = ByteData.sublistView(Uint8List.fromList(f.bytes));
    return data.getFloat32(0, Endian.little);
  }
  return null;
}

String? _singleString(List<_ProtoField> fields, int number) {
  for (final f in fields) {
    if (f.number == number && f.wireType == 2) {
      return utf8.decode(f.bytes, allowMalformed: true);
    }
  }
  return null;
}

/// Repeated int64: accepts both unpacked (tag,value per element) and packed
/// (one length-delimited field holding the varints) encodings. Packed
/// payloads carry NO inner tags - they are raw concatenated varints - so the
/// packed branch reads consecutive varints until the bytes run out and never
/// reuses [readAll].
List<int> _intList(List<_ProtoField> fields, int number) {
  final out = <int>[];
  for (final f in fields) {
    if (f.number != number) continue;
    if (f.wireType == 0) {
      out.add(f.varint);
    } else if (f.wireType == 2) {
      out.addAll(_readRawVarints(f.bytes));
    }
  }
  return out;
}

List<int> _readRawVarints(List<int> bytes) {
  final reader = _ProtoReader(bytes);
  final out = <int>[];
  while (reader._i < bytes.length) {
    out.add(reader._readVarint());
  }
  return out;
}

List<List<int>> _messages(List<_ProtoField> fields, int number) => [
      for (final f in fields)
        if (f.number == number && f.wireType == 2) f.bytes,
    ];

List<int> encodeMihonBackup(MihonBackup backup, {required String komaPayloadJson}) {
  final w = _ProtoWriter();
  for (final m in backup.manga) {
    w.bytesField(1, _encodeManga(m));
  }
  for (var i = 0; i < backup.categories.length; i++) {
    final cw = _ProtoWriter()
      ..stringField(1, backup.categories[i])
      ..intField(2, i);
    w.bytesField(2, cw.take());
  }
  for (final s in backup.sources) {
    final sw = _ProtoWriter()
      ..stringField(1, s.name)
      ..intField(2, s.sourceId);
    w.bytesField(101, sw.take());
  }
  for (final sp in backup.sourcePreferences) {
    final encoded = _encodeSourcePreferences(sp);
    if (encoded != null) {
      w.bytesField(105, encoded);
    }
  }
  for (final repoUrl in backup.extensionRepos) {
    final baseUrl = _mihonRepoBaseUrl(repoUrl);
    if (baseUrl.isEmpty) continue;
    final rw = _ProtoWriter()
      ..stringField(1, baseUrl)
      ..stringField(2, _mihonRepoDisplayName(baseUrl))
      ..stringField(4, baseUrl);
    w.bytesField(106, rw.take());
  }
  w.stringField(50, komaPayloadJson);
  return w.take();
}

String _mihonRepoBaseUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.endsWith('/index.min.json')) {
    return trimmed.substring(0, trimmed.length - '/index.min.json'.length);
  }
  return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
}

String _mihonRepoDisplayName(String baseUrl) {
  final uri = Uri.tryParse(baseUrl);
  if (uri == null || uri.host.isEmpty) return baseUrl;
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  return segs.isEmpty ? uri.host : '${uri.host}/${segs.first}';
}

String _komaRepoUrlFromMihonBase(String baseUrl) {
  final trimmed = baseUrl.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.endsWith('.json')) return trimmed;
  return trimmed.endsWith('/')
      ? '${trimmed}index.min.json'
      : '$trimmed/index.min.json';
}

List<int> _encodeManga(MihonBackupManga m) {
  final w = _ProtoWriter()
    ..intField(1, m.source)
    ..stringField(2, m.url)
    ..stringField(3, m.title)
    ..stringField(9, m.thumbnailUrl)
    ..intField(13, m.dateAddedMs)
    ..intField(14, m.viewer)
    ..boolField(100, m.favorite);
  for (final c in m.chapters) {
    final cw = _ProtoWriter()
      ..stringField(1, c.url)
      ..stringField(2, c.name);
    if (c.scanlator.isNotEmpty) cw.stringField(3, c.scanlator);
    cw
      ..boolField(4, c.read)
      ..boolField(5, c.bookmark)
      ..intField(6, c.lastPageRead);
    if (c.dateFetchMs > 0) cw.intField(7, c.dateFetchMs);
    if (c.dateUploadMs > 0) cw.intField(8, c.dateUploadMs);
    if (c.chapterNumber != 0) cw.floatField(9, c.chapterNumber);
    cw.intField(10, c.sourceOrder);
    w.bytesField(16, cw.take());
  }
  for (final cat in m.categories) {
    w.intField(17, cat);
  }
  for (final t in m.tracking) {
    final tw = _ProtoWriter()
      ..intField(1, t.syncId)
      ..intField(2, t.libraryId)
      ..stringField(5, t.title)
      ..intField(100, t.mediaId);
    w.bytesField(18, tw.take());
  }
  // Field 104 is REPEATED: one message per read chapter, not one per title.
  for (final h in m.history) {
    if (h.url.isEmpty) continue;
    final hw = _ProtoWriter()
      ..stringField(1, h.url)
      ..intField(2, h.lastReadMs);
    if (h.readDurationMs > 0) hw.intField(3, h.readDurationMs);
    w.bytesField(104, hw.take());
  }
  // 105 = update strategy (0 is Mihon's default, so omit it), 106 = the row's
  // own modification time, which is what Mihon compares when merging.
  if (m.updateStrategy != 0) w.intField(105, m.updateStrategy);
  if (m.lastModifiedMs > 0) w.intField(106, m.lastModifiedMs);
  return w.take();
}

class DecodedBackup {
  const DecodedBackup({required this.mihon, this.komaPayloadJson});
  final MihonBackup mihon;
  final String? komaPayloadJson;
}

/// Offloads gzip decompression and protobuf decoding to a background isolate
/// so large backups never hitch the UI thread.
Future<DecodedBackup> decodeBackupBytesAsync(List<int> raw) {
  final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
  return Isolate.run(() => decodeBackupBytes(bytes));
}

/// Encodes [backup] as a standalone human-readable UTF-8 JSON file in one pass
/// (directly from the payload map without a redundant encode -> decode cycle).
Uint8List encodeJsonBackupBytes(KomaBackup backup) {
  const encoder = JsonEncoder.withIndent('  ');
  return Uint8List.fromList(utf8.encode(encoder.convert(komaPayloadToMap(backup))));
}

/// Offloads pretty-printed JSON encoding to a background isolate so large
/// library exports never hitch the UI thread.
Future<Uint8List> encodeJsonBackupBytesAsync(KomaBackup backup) =>
    Isolate.run(() => encodeJsonBackupBytes(backup));

DecodedBackup decodeBackupBytes(List<int> raw) {
  var data = raw;
  if (data.length >= 2 && data[0] == 0x1f && data[1] == 0x8b) {
    try {
      data = gzip.decode(data);
    } catch (_) {
      throw const BackupFormatException('gzip payload is corrupt');
    }
  }
  // Sniff standalone Koma JSON backups (leading `{` after optional whitespace/BOM).
  var firstNonWs = 0;
  if (data.length >= 3 &&
      data[0] == 0xEF &&
      data[1] == 0xBB &&
      data[2] == 0xBF) {
    firstNonWs = 3;
  }
  while (firstNonWs < data.length &&
      (data[firstNonWs] == 0x20 ||
          data[firstNonWs] == 0x09 ||
          data[firstNonWs] == 0x0A ||
          data[firstNonWs] == 0x0D)) {
    firstNonWs++;
  }
  if (firstNonWs < data.length && data[firstNonWs] == 0x7b) {
    try {
      final jsonStr = utf8.decode(data.sublist(firstNonWs));
      final parsed = jsonDecode(jsonStr);
      if (parsed is Map<String, dynamic> &&
          (parsed.containsKey('schemaVersion') || parsed.containsKey('saved'))) {
        return DecodedBackup(
          mihon: MihonBackup(manga: const [], categories: const [], sources: const []),
          komaPayloadJson: jsonStr,
        );
      }
    } catch (_) {
      throw const BackupFormatException('JSON backup payload is corrupt');
    }
    throw const BackupFormatException('not a Koma JSON backup');
  }
  final List<_ProtoField> fields;
  try {
    fields = _ProtoReader(data).readAll();
  } on BackupFormatException {
    rethrow;
  } catch (_) {
    throw const BackupFormatException('not a protobuf backup');
  }

  final rawCategories = <({String name, int order, int index})>[];
  var catIndex = 0;
  for (final bytes in _messages(fields, 2)) {
    final cf = _ProtoReader(bytes).readAll();
    final name = _singleString(cf, 1);
    if (name != null) {
      rawCategories.add((
        name: name,
        order: _singleInt(cf, 2) ?? catIndex,
        index: catIndex,
      ));
    }
    catIndex++;
  }
  rawCategories.sort((a, b) {
    final cmp = a.order.compareTo(b.order);
    return cmp != 0 ? cmp : a.index.compareTo(b.index);
  });
  final categories = <String>[for (final c in rawCategories) c.name];
  final categoryByOrder = <int, String>{
    for (final c in rawCategories) c.order: c.name,
  };
  final sources = <MihonBackupSource>[
    for (final bytes in _messages(fields, 101))
      MihonBackupSource(
        sourceId: _singleInt(_ProtoReader(bytes).readAll(), 2) ?? 0,
        name: _singleString(_ProtoReader(bytes).readAll(), 1) ?? '',
      ),
  ];
  final manga = <MihonBackupManga>[
    for (final bytes in _messages(fields, 1)) _decodeManga(bytes),
  ];
  final extensionRepos = <String>[
    for (final bytes in _messages(fields, 106))
      if (_singleString(_ProtoReader(bytes).readAll(), 1) case final baseUrl?)
        if (_komaRepoUrlFromMihonBase(baseUrl) case final normalized
            when normalized.isNotEmpty)
          normalized,
  ];
  final sourcePreferences = <MihonBackupSourcePreferences>[
    for (final bytes in _messages(fields, 105))
      ?_decodeSourcePreferences(bytes),
  ];
  return DecodedBackup(
    mihon: MihonBackup(
      manga: manga,
      categories: categories,
      categoryByOrder: categoryByOrder,
      sources: sources,
      extensionRepos: extensionRepos,
      sourcePreferences: sourcePreferences,
    ),
    komaPayloadJson: _singleString(fields, 50),
  );
}

List<int>? _encodeSourcePreferences(MihonBackupSourcePreferences sp) {
  if (sp.sourceKey.isEmpty || sp.prefs.isEmpty) return null;
  final w = _ProtoWriter()..stringField(1, sp.sourceKey);
  var wroteAny = false;
  for (final pref in sp.prefs) {
    final valueBytes = _encodePreferenceValue(pref.type, pref.value);
    if (valueBytes == null) continue;
    final pw = _ProtoWriter()
      ..stringField(1, pref.key)
      ..bytesField(2, valueBytes);
    w.bytesField(2, pw.take());
    wroteAny = true;
  }
  return wroteAny ? w.take() : null;
}

List<int>? _encodePreferenceValue(String type, Object value) {
  final inner = _ProtoWriter();
  final shortType = type.split('.').last;
  switch (shortType) {
    case 'StringPreferenceValue':
      if (value is! String) return null;
      inner.stringField(1, value);
    case 'BooleanPreferenceValue':
      if (value is! bool) return null;
      inner.boolField(1, value);
    case 'IntPreferenceValue':
      if (value is! int) return null;
      inner.intField(1, value);
    case 'LongPreferenceValue':
      if (value is! int) return null;
      inner.intField(1, value);
    case 'FloatPreferenceValue':
      if (value is! num) return null;
      inner.floatField(1, value.toDouble());
    case 'StringSetPreferenceValue':
      if (value is! List) return null;
      for (final item in value) {
        inner.stringField(1, item.toString());
      }
    default:
      return null;
  }
  final outer = _ProtoWriter()
    ..stringField(1, type)
    ..bytesField(2, inner.take());
  return outer.take();
}

MihonBackupSourcePreferences? _decodeSourcePreferences(List<int> bytes) {
  final fields = _ProtoReader(bytes).readAll();
  final sourceKey = _singleString(fields, 1) ?? '';
  if (sourceKey.isEmpty) return null;
  final prefs = <MihonBackupPreference>[];
  for (final pBytes in _messages(fields, 2)) {
    final pf = _ProtoReader(pBytes).readAll();
    final key = _singleString(pf, 1) ?? '';
    if (key.isEmpty) continue;
    final valueMsgs = _messages(pf, 2);
    if (valueMsgs.isEmpty) continue;
    final vf = _ProtoReader(valueMsgs.first).readAll();
    final type = _singleString(vf, 1) ?? '';
    final payloadMsgs = _messages(vf, 2);
    if (type.isEmpty || payloadMsgs.isEmpty) continue;
    final decodedValue = _decodePreferenceValue(type, payloadMsgs.first);
    if (decodedValue == null) continue;
    prefs.add(MihonBackupPreference(
      key: key,
      type: type,
      value: decodedValue,
    ));
  }
  if (prefs.isEmpty) return null;
  return MihonBackupSourcePreferences(sourceKey: sourceKey, prefs: prefs);
}

Object? _decodePreferenceValue(String type, List<int> innerBytes) {
  final fields = _ProtoReader(innerBytes).readAll();
  final shortType = type.split('.').last;
  switch (shortType) {
    case 'StringPreferenceValue':
      return _singleString(fields, 1) ?? '';
    case 'BooleanPreferenceValue':
      return (_singleInt(fields, 1) ?? 0) != 0;
    case 'IntPreferenceValue':
    case 'LongPreferenceValue':
      return _singleInt(fields, 1) ?? 0;
    case 'FloatPreferenceValue':
      return _singleFloat(fields, 1) ?? 0.0;
    case 'StringSetPreferenceValue':
      return <String>[
        for (final f in fields)
          if (f.number == 1 && f.wireType == 2)
            utf8.decode(f.bytes, allowMalformed: true),
      ];
    default:
      // Preserve compatibility by skipping unknown preference value types.
      return null;
  }
}

MihonBackupManga _decodeManga(List<int> bytes) {
  final fields = _ProtoReader(bytes).readAll();
  final chapters = <MihonBackupChapter>[
    for (final cBytes in _messages(fields, 16))
      () {
        final cf = _ProtoReader(cBytes).readAll();
        return MihonBackupChapter(
          url: _singleString(cf, 1) ?? '',
          name: _singleString(cf, 2) ?? '',
          scanlator: _singleString(cf, 3) ?? '',
          read: (_singleInt(cf, 4) ?? 0) != 0,
          bookmark: (_singleInt(cf, 5) ?? 0) != 0,
          lastPageRead: _singleInt(cf, 6) ?? 0,
          dateFetchMs: _singleInt(cf, 7) ?? 0,
          dateUploadMs: _singleInt(cf, 8) ?? 0,
          chapterNumber: _singleFloat(cf, 9) ?? 0,
          sourceOrder: _singleInt(cf, 10) ?? 0,
        );
      }(),
  ];
  final tracking = <MihonBackupTracking>[
    for (final tBytes in _messages(fields, 18))
      () {
        final tf = _ProtoReader(tBytes).readAll();
        // Field 100 is mediaId (int64); older Tachiyomi backups wrote legacy
        // field 3 (mediaIdInt), sometimes alongside an explicit 0 on field 100.
        final id100 = _singleInt(tf, 100) ?? 0;
        return MihonBackupTracking(
          syncId: _singleInt(tf, 1) ?? 0,
          libraryId: _singleInt(tf, 2) ?? 0,
          mediaId: id100 > 0 ? id100 : (_singleInt(tf, 3) ?? 0),
          title: _singleString(tf, 5) ?? '',
        );
      }(),
  ];
  // Repeated, not a single overwrite: every entry must survive so a restore
  // rebuilds the whole reading log instead of one chapter's timestamp.
  final history = <MihonBackupHistory?>[
    for (final hBytes in _messages(fields, 104))
      () {
        final hf = _ProtoReader(hBytes).readAll();
        final url = _singleString(hf, 1) ?? '';
        if (url.isEmpty) return null;
        return MihonBackupHistory(
          url: url,
          lastReadMs: _singleInt(hf, 2) ?? 0,
          readDurationMs: _singleInt(hf, 3) ?? 0,
        );
      }(),
  ].whereType<MihonBackupHistory>().toList(growable: false);
  final viewerFlags = _singleInt(fields, 103);
  final viewerRaw = _singleInt(fields, 14) ?? 0;
  return MihonBackupManga(
    source: _singleInt(fields, 1) ?? 0,
    url: _singleString(fields, 2) ?? '',
    title: _singleString(fields, 3) ?? '',
    thumbnailUrl: _singleString(fields, 9) ?? '',
    dateAddedMs: _singleInt(fields, 13) ?? 0,
    viewer: (viewerFlags ?? viewerRaw) & 0x7,
    favorite: (_singleInt(fields, 100) ?? 1) != 0,
    chapters: chapters,
    categories: _intList(fields, 17),
    tracking: tracking,
    history: history,
    updateStrategy: _singleInt(fields, 105) ?? 0,
    lastModifiedMs: _singleInt(fields, 106) ?? 0,
  );
}
