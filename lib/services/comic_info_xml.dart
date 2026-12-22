/// Generates Mihon/Komikku-compatible `ComicInfo.xml` sidecar metadata for
/// downloaded chapters so local archives interoperate with Komga, Kavita,
/// YACReader, and Mihon's `LocalSource`.
library;

/// Escapes XML text content and attribute values safely.
String escapeXml(String input) => input
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String _formatNumber(double n) =>
    n == n.truncateToDouble() ? n.truncate().toString() : n.toString();

/// Builds a well-formed UTF-8 `ComicInfo.xml` document for one chapter.
String buildComicInfoXml({
  required String series,
  String? title,
  double? number,
  List<String> writers = const [],
  List<String> pencillers = const [],
  List<String> genres = const [],
  String? summary,
  String? scanlator,
  DateTime? publishedAt,
  int? pageCount,
}) {
  final buf = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="utf-8"?>')
    ..writeln('<ComicInfo xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">')
    ..writeln('  <Series>${escapeXml(series)}</Series>');

  final trimmedTitle = title?.trim() ?? '';
  if (trimmedTitle.isNotEmpty) {
    buf.writeln('  <Title>${escapeXml(trimmedTitle)}</Title>');
  }
  if (number != null && number >= 0) {
    buf.writeln('  <Number>${escapeXml(_formatNumber(number))}</Number>');
  }
  final cleanWriters = [
    for (final w in writers)
      if (w.trim().isNotEmpty) w.trim(),
  ];
  if (cleanWriters.isNotEmpty) {
    buf.writeln('  <Writer>${escapeXml(cleanWriters.join(', '))}</Writer>');
  }
  final cleanPencillers = [
    for (final p in pencillers)
      if (p.trim().isNotEmpty) p.trim(),
  ];
  if (cleanPencillers.isNotEmpty) {
    buf.writeln('  <Penciller>${escapeXml(cleanPencillers.join(', '))}</Penciller>');
  }
  final cleanGenres = [
    for (final g in genres)
      if (g.trim().isNotEmpty) g.trim(),
  ];
  if (cleanGenres.isNotEmpty) {
    buf.writeln('  <Genre>${escapeXml(cleanGenres.join(', '))}</Genre>');
  }
  final trimmedSummary = summary?.trim() ?? '';
  if (trimmedSummary.isNotEmpty) {
    buf.writeln('  <Summary>${escapeXml(trimmedSummary)}</Summary>');
  }
  final trimmedScanlator = scanlator?.trim() ?? '';
  if (trimmedScanlator.isNotEmpty) {
    buf.writeln('  <ScanInformation>${escapeXml(trimmedScanlator)}</ScanInformation>');
  }
  if (publishedAt != null) {
    buf
      ..writeln('  <Year>${publishedAt.year}</Year>')
      ..writeln('  <Month>${publishedAt.month}</Month>')
      ..writeln('  <Day>${publishedAt.day}</Day>');
  }
  if (pageCount != null && pageCount > 0) {
    buf.writeln('  <PageCount>$pageCount</PageCount>');
  }
  buf.writeln('</ComicInfo>');
  return buf.toString();
}
