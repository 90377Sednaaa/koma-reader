import 'package:flutter/foundation.dart';

/// A source a restore referenced but this device cannot run yet.
///
/// Kept so a library restored from a Mihon backup never loses titles whose
/// extension is not installed: the row still exists, still shows its cover,
/// and can name the extension the user needs to add. Installing the extension
/// makes the entry resolvable again with no further migration.
@immutable
class StubSource {
  const StubSource({
    required this.sourceId,
    this.name = '',
    this.lang = '',
  });

  /// Koma source id (`mihon_<numericId>`).
  final String sourceId;

  /// Display name the backup carried for this source, when it had one.
  final String name;

  /// ISO language code the backup carried, when it had one.
  final String lang;

  /// Human label for copy: the name, else the raw id so the user can still
  /// search for it.
  String get label => name.isNotEmpty ? name : sourceId;

  Map<String, Object?> toMap() => {
        'name': name,
        'lang': lang,
      };

  factory StubSource.fromMap(String sourceId, Map<Object?, Object?> map) =>
      StubSource(
        sourceId: sourceId,
        name: '${map['name'] ?? ''}',
        lang: '${map['lang'] ?? ''}',
      );

  @override
  bool operator ==(Object other) =>
      other is StubSource &&
      other.sourceId == sourceId &&
      other.name == name &&
      other.lang == lang;

  @override
  int get hashCode => Object.hash(sourceId, name, lang);

  @override
  String toString() => 'StubSource($sourceId, $name)';
}
