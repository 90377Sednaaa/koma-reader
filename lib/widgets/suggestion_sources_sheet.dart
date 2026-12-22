import 'package:material_ui/material_ui.dart';

import '../services/metadata/suggestions_preferences.dart';
import '../theme/app_theme.dart';
import '../theme/koma_typography.dart';
import '../tracker/tracker_service_id.dart';
import 'glass/glass.dart';
import 'koma_toast.dart';
import 'tracker_badge.dart' show TrackerLogo;

/// Official brand logo badge for external tracker/suggestion databases.
///
/// Delegates to [TrackerLogo] so every tracker renders its real official mark
/// consistently across Suggestions, Integrations, and Title Details.
class TrackerMonogramBadge extends StatelessWidget {
  const TrackerMonogramBadge({
    super.key,
    required this.service,
    this.size = 40,
  });

  final TrackerServiceId service;
  final double size;

  @override
  Widget build(BuildContext context) {
    return TrackerLogo(service: service, size: size);
  }
}

/// Shared bottom sheet letting the user enable any combination of AniList,
/// MyAnimeList, and Kitsu for Suggestions (or pick just one).
Future<void> showSuggestionSourcesSheet(
  BuildContext context, {
  SuggestionsPreferences? preferences,
}) async {
  final prefs = preferences ?? SuggestionsPreferences.instance;
  await prefs.load();
  if (!context.mounted) return;

  await showKomaGlassSheet<void>(
    context: context,
    title: 'Suggestion sources',
    subtitle: 'Combine multiple databases or pick just one.',
    builder: (sheetContext) => ListenableBuilder(
      listenable: prefs,
      builder: (ctx, _) {
        final koma = ctx.komaColors;
        Future<void> toggle(TrackerServiceId id, bool value) async {
          final ok = await prefs.setEnabled(id, value);
          if (!ok && sheetContext.mounted) {
            showKomaToast(
              sheetContext,
              message: 'Keep at least one suggestion source enabled',
              icon: Icons.info_outline_rounded,
            );
          }
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SuggestionProviderTile(
                service: TrackerServiceId.anilist,
                subtitle: 'Community recommendations & franchise relations',
                value: prefs.isEnabled(TrackerServiceId.anilist),
                onChanged: (v) => toggle(TrackerServiceId.anilist, v),
              ),
              _SuggestionProviderTile(
                service: TrackerServiceId.mal,
                subtitle: 'Community votes & relations via Jikan',
                value: prefs.isEnabled(TrackerServiceId.mal),
                onChanged: (v) => toggle(TrackerServiceId.mal, v),
              ),
              _SuggestionProviderTile(
                service: TrackerServiceId.kitsu,
                subtitle: 'Similar by tags & franchise relations',
                value: prefs.isEnabled(TrackerServiceId.kitsu),
                onChanged: (v) => toggle(TrackerServiceId.kitsu, v),
              ),
              _SuggestionProviderTile(
                service: TrackerServiceId.mangaupdates,
                subtitle: 'Community & category recommendations plus relations',
                value: prefs.isEnabled(TrackerServiceId.mangaupdates),
                onChanged: (v) => toggle(TrackerServiceId.mangaupdates, v),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: Text(
                  'Titles recommended by multiple enabled sources appear first.',
                  style: ctx.komaText.meta.copyWith(
                    color: koma.textMuted,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _SuggestionProviderTile extends StatelessWidget {
  const _SuggestionProviderTile({
    required this.service,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final TrackerServiceId service;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    return SwitchListTile(
      key: Key('suggestion_source_switch_${service.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      secondary: TrackerMonogramBadge(service: service, size: 36),
      title: Text(
        service.displayName,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: koma.textPrimary,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          fontSize: 12,
          color: koma.textMuted,
          height: 1.3,
        ),
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}
