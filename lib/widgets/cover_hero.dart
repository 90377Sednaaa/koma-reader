import 'package:material_ui/material_ui.dart';

/// Builds a deterministic, collision-free identifier for a manga cover.
///
/// When [section] is specified, it scopes the tag to that section (e.g.
/// 'home-continue', 'home-latest', 'library') preventing collisions across
/// multiple rails on the same route.
String coverHeroTag({
  required String sourceId,
  required String key,
  int? malId,
  String? section,
}) {
  final prefix = section != null && section.isNotEmpty
      ? 'hero-cover-$section'
      : 'hero-cover';
  if (sourceId.isNotEmpty && key.isNotEmpty) {
    return '$prefix-$sourceId:$key';
  }
  return '$prefix-mal:${malId ?? 0}';
}

/// Cover wrapper maintained for layout and backward compatibility.
///
/// Hero flights are omitted to eliminate diagonal transform lag during
/// native horizontal Cupertino page route slide transitions.
class CoverHero extends StatelessWidget {
  const CoverHero({
    super.key,
    required this.tag,
    this.borderRadius = 12.0,
    required this.child,
  });

  final String tag;
  final double borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return child;
  }
}
