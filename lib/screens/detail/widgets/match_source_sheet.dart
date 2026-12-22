import 'package:material_ui/material_ui.dart';

import '../../../models/bookmark.dart';
import '../../../services/source_matcher.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/koma_typography.dart';
import '../../../widgets/cover_image.dart';
import '../../../widgets/koma_morphing_loader.dart';

/// Picks a different installed source for a title whose own source is gone.
///
/// Reached from the missing-source state on the detail screen. Searches on
/// open, because a title with no readable source has exactly one useful thing
/// to show: where else it exists.
class MatchSourceSheet extends StatefulWidget {
  const MatchSourceSheet({
    super.key,
    required this.bookmark,
    required this.matcher,
  });

  final Bookmark bookmark;
  final SourceMatcher matcher;

  @override
  State<MatchSourceSheet> createState() => _MatchSourceSheetState();
}

class _MatchSourceSheetState extends State<MatchSourceSheet> {
  List<SourceMatch>? _matches;
  bool _searching = true;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    if (!_searching) setState(() => _searching = true);
    final matches = await widget.matcher.searchAll(widget.bookmark.title);
    if (!mounted) return;
    setState(() {
      _matches = matches;
      _searching = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final matches = _matches;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(
            'Searching installed sources for “${widget.bookmark.title}”.',
            style: context.komaText.meta.copyWith(color: colors.textMuted),
          ),
        ),
        if (_searching)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: KomaMorphingLoader(size: 28)),
          )
        else if (matches == null || matches.isEmpty)
          _EmptyMatches(onRetry: _search)
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 380),
            child: ListView.separated(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: matches.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (context, index) =>
                  _MatchRow(match: matches[index]),
            ),
          ),
      ],
    );
  }
}

class _MatchRow extends StatelessWidget {
  const _MatchRow({required this.match});

  final SourceMatch match;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return InkWell(
      key: ValueKey('match-source-${match.source.id}-${match.entry.key}'),
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.of(context).pop(match),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: 40,
              height: 56,
              child: CoverImage(url: match.entry.coverUrl, borderRadius: 6),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    match.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.bodySmallStrong,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    match.sourceName,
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
  }
}

class _EmptyMatches extends StatelessWidget {
  const _EmptyMatches({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 20, 8, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.search_off_rounded, size: 32, color: colors.textMuted),
          const SizedBox(height: 12),
          Text(
            'No installed source carries this title',
            textAlign: TextAlign.center,
            style: context.komaText.bodySmallStrong.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: Text(
              'Install the extension this title came from, or try again once '
              'your sources are reachable.',
              textAlign: TextAlign.center,
              style: context.komaText.meta.copyWith(
                color: colors.textMuted,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextButton(
            onPressed: onRetry,
            child: const Text('Search again'),
          ),
        ],
      ),
    );
  }
}
