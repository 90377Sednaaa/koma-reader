import 'package:material_ui/material_ui.dart';

import '../../../services/chapter_source.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/koma_typography.dart';
import '../../../widgets/cover_image.dart';
import '../../../widgets/glass/koma_glass_sheet.dart';

/// One search hit the title matcher refused, paired with the source it came
/// from.
@immutable
class NearMissCandidate {
  const NearMissCandidate({required this.source, required this.entry});

  final ChapterSource source;
  final SourceEntry entry;

  String get title => entry.title.isNotEmpty ? entry.title : entry.key;
}

/// Offers the search hits that no automatic match confirmed, so a reader can
/// say which one is the title they meant.
///
/// Suggestions carry AniList titles, which are frequently a translation of
/// what a source lists. Rather than claim the source has never heard of the
/// title, the detail screen hands the hits over - the same pick the reader
/// would otherwise make by leaving the app and searching by hand.
Future<NearMissCandidate?> showNearMissSheet({
  required BuildContext context,
  required String title,
  required List<NearMissCandidate> candidates,
}) {
  return showKomaGlassSheet<NearMissCandidate>(
    context: context,
    title: 'Choose the right title',
    subtitle: 'Search results for “$title” that no exact match confirmed.',
    maxHeightFactor: 0.8,
    builder: (_) => _NearMissList(candidates: candidates),
  );
}

class _NearMissList extends StatelessWidget {
  const _NearMissList({required this.candidates});

  final List<NearMissCandidate> candidates;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 420),
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: candidates.length,
        separatorBuilder: (_, _) => const SizedBox(height: 4),
        itemBuilder: (context, index) {
          final candidate = candidates[index];
          return InkWell(
            key: ValueKey(
              'near-miss-${candidate.source.id}-${candidate.entry.key}',
            ),
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.of(context).pop(candidate),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 42,
                    height: 58,
                    child: CoverImage(
                      url: candidate.entry.coverUrl,
                      borderRadius: 6,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          candidate.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.komaText.bodySmallStrong,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          candidate.source.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.komaText.meta.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
