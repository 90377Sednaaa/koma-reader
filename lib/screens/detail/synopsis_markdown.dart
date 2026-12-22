import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// A single inline piece produced by [parseSynopsisMarkdown].
@immutable
class SynopsisSegment {
  const SynopsisSegment({
    required this.text,
    this.bold = false,
    this.italic = false,
    this.url,
    this.isDivider = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final String? url;
  final bool isDivider;

  bool get isLink => url != null;
}

/// Parses lightweight Markdown commonly returned by community extensions
/// (external source, external source, etc.) into inline [SynopsisSegment]s.
///
/// Supports:
/// - `**bold**` / `__bold__`
/// - `*italic*` / `_italic_` (with word-boundary guard for underscores)
/// - `***bold italic***`
/// - `[label](https://...)` links and bare `http(s)://...` URLs
/// - Backslash escapes (`\-`, `\---`, `\*`, `\_`, `\[`, `\]`, etc.)
/// - List bullets (`- item`, `\- item`) normalized to `• item`
/// - Standalone horizontal rule lines (`---`, `\---`, `***`) rendered as a
///   subtle divider line.
List<SynopsisSegment> parseSynopsisMarkdown(String raw) {
  if (raw.isEmpty) return const [];

  final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  final segments = <SynopsisSegment>[];

  for (var i = 0; i < lines.length; i++) {
    if (i > 0) {
      segments.add(const SynopsisSegment(text: '\n'));
    }
    final line = lines[i];

    // Standalone horizontal rule: `---`, `\---`, `***`, `___`.
    if (_dividerLinePattern.hasMatch(line)) {
      segments.add(
        const SynopsisSegment(text: '────────────', isDivider: true),
      );
      continue;
    }

    // Bullet item: `- foo` or `\- foo`.
    final bulletMatch = _bulletLinePattern.firstMatch(line);
    if (bulletMatch != null) {
      final indent = bulletMatch.group(1) ?? '';
      segments.add(SynopsisSegment(text: '$indent• '));
      _parseInline(line.substring(bulletMatch.end), segments);
      continue;
    }

    _parseInline(line, segments);
  }

  return _mergeAdjacentPlain(segments);
}

final RegExp _dividerLinePattern = RegExp(r'^\s*\\?(-{3,}|\*{3,}|_{3,})\s*$');
final RegExp _bulletLinePattern = RegExp(r'^(\s*)\\?[-*•]\s+');

// Order matters: links first, then ***bold italic***, **bold**, __bold__,
// *italic*, _italic_, bare URLs, and backslash escapes.
final RegExp _inlineTokenPattern = RegExp(
  r'\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)'
  r'|\*\*\*([^\*\n]+?)\*\*\*'
  r'|\*\*([^\*\n]+?)\*\*'
  r'|(?<!\w)__([^_\n]+?)__(?!\w)'
  r'|\*([^\*\n]+?)\*'
  r'|(?<!\w)_([^_\n]+?)_(?!\w)'
  r'|(https?:\/\/[^\s<>\[\]()]+)'
  r'|\\([\\`*_{}\[\]()#+\-.!~>])',
);

final RegExp _trailingUrlPunctPattern = RegExp(r'[.,;:!?]+$');

void _parseInline(
  String input,
  List<SynopsisSegment> out, {
  bool bold = false,
  bool italic = false,
  String? url,
}) {
  if (input.isEmpty) return;

  var cursor = 0;
  for (final match in _inlineTokenPattern.allMatches(input)) {
    if (match.start > cursor) {
      out.add(
        SynopsisSegment(
          text: input.substring(cursor, match.start),
          bold: bold,
          italic: italic,
          url: url,
        ),
      );
    }

    final linkLabel = match.group(1);
    final linkUrl = match.group(2);
    final boldItalicText = match.group(3);
    final boldStarText = match.group(4);
    final boldUnderText = match.group(5);
    final italicStarText = match.group(6);
    final italicUnderText = match.group(7);
    final bareUrl = match.group(8);
    final escapedChar = match.group(9);

    if (linkLabel != null && linkUrl != null) {
      _parseInline(
        linkLabel,
        out,
        bold: bold,
        italic: italic,
        url: linkUrl,
      );
    } else if (boldItalicText != null) {
      _parseInline(
        boldItalicText,
        out,
        bold: true,
        italic: true,
        url: url,
      );
    } else if (boldStarText != null) {
      _parseInline(
        boldStarText,
        out,
        bold: true,
        italic: italic,
        url: url,
      );
    } else if (boldUnderText != null) {
      _parseInline(
        boldUnderText,
        out,
        bold: true,
        italic: italic,
        url: url,
      );
    } else if (italicStarText != null) {
      _parseInline(
        italicStarText,
        out,
        bold: bold,
        italic: true,
        url: url,
      );
    } else if (italicUnderText != null) {
      _parseInline(
        italicUnderText,
        out,
        bold: bold,
        italic: true,
        url: url,
      );
    } else if (bareUrl != null) {
      final cleaned = bareUrl.replaceFirst(_trailingUrlPunctPattern, '');
      final trailing = bareUrl.substring(cleaned.length);
      if (cleaned.isNotEmpty) {
        out.add(
          SynopsisSegment(
            text: cleaned,
            bold: bold,
            italic: italic,
            url: url ?? cleaned,
          ),
        );
      }
      if (trailing.isNotEmpty) {
        out.add(
          SynopsisSegment(
            text: trailing,
            bold: bold,
            italic: italic,
            url: url,
          ),
        );
      }
    } else if (escapedChar != null) {
      out.add(
        SynopsisSegment(
          text: escapedChar,
          bold: bold,
          italic: italic,
          url: url,
        ),
      );
    }

    cursor = match.end;
  }

  if (cursor < input.length) {
    out.add(
      SynopsisSegment(
        text: input.substring(cursor),
        bold: bold,
        italic: italic,
        url: url,
      ),
    );
  }
}

List<SynopsisSegment> _mergeAdjacentPlain(List<SynopsisSegment> raw) {
  if (raw.length <= 1) return raw;
  final merged = <SynopsisSegment>[];
  for (final seg in raw) {
    if (merged.isNotEmpty &&
        !seg.isLink &&
        !seg.isDivider &&
        !merged.last.isLink &&
        !merged.last.isDivider &&
        merged.last.bold == seg.bold &&
        merged.last.italic == seg.italic) {
      merged[merged.length - 1] = SynopsisSegment(
        text: merged.last.text + seg.text,
        bold: seg.bold,
        italic: seg.italic,
      );
    } else {
      merged.add(seg);
    }
  }
  return merged;
}

/// Builds a [TextSpan] tree from parsed [segments] suitable for both
/// [TextPainter] height measurement and [Text.rich] rendering.
///
/// Pass [recognizerForIndex] when rendering interactively so each link segment
/// reuses a state-owned [TapGestureRecognizer] without leaking across rebuilds.
TextSpan buildSynopsisTextSpan({
  required List<SynopsisSegment> segments,
  required TextStyle baseStyle,
  required Color boldColor,
  required Color linkColor,
  TapGestureRecognizer? Function(int segmentIndex, String url)?
      recognizerForIndex,
}) {
  return TextSpan(
    style: baseStyle,
    children: [
      for (var i = 0; i < segments.length; i++)
        _spanForSegment(
          index: i,
          segment: segments[i],
          baseStyle: baseStyle,
          boldColor: boldColor,
          linkColor: linkColor,
          recognizerForIndex: recognizerForIndex,
        ),
    ],
  );
}

TextSpan _spanForSegment({
  required int index,
  required SynopsisSegment segment,
  required TextStyle baseStyle,
  required Color boldColor,
  required Color linkColor,
  TapGestureRecognizer? Function(int segmentIndex, String url)?
      recognizerForIndex,
}) {
  if (segment.isDivider) {
    return TextSpan(
      text: segment.text,
      style: baseStyle.copyWith(
        color: baseStyle.color?.withValues(alpha: 0.25),
        letterSpacing: -0.5,
      ),
    );
  }

  if (segment.isLink) {
    return TextSpan(
      text: segment.text,
      style: baseStyle.copyWith(
        color: linkColor,
        fontWeight: segment.bold ? FontWeight.w700 : FontWeight.w600,
        fontStyle: segment.italic ? FontStyle.italic : null,
        decoration: TextDecoration.underline,
        decorationColor: linkColor.withValues(alpha: 0.45),
      ),
      recognizer: recognizerForIndex?.call(index, segment.url!),
    );
  }

  if (segment.bold || segment.italic) {
    return TextSpan(
      text: segment.text,
      style: baseStyle.copyWith(
        color: segment.bold ? boldColor : null,
        fontWeight: segment.bold ? FontWeight.w700 : null,
        fontStyle: segment.italic ? FontStyle.italic : null,
      ),
    );
  }

  return TextSpan(text: segment.text);
}
