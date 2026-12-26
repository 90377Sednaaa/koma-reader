import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../providers/tracker_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../theme/koma_typography.dart';
import '../../../tracker/tracker_connect_flow.dart';
import '../../../tracker/tracker_service_id.dart';
import '../../../widgets/tracker_badge.dart' show TrackerLogo;

/// Step 5: Optional multi-tracker sign-in reusing the shared zero-secret
/// OAuth / credential connect flow for AniList, MAL, Kitsu, and MangaUpdates.
class OnboardingTrackersStep extends StatelessWidget {
  const OnboardingTrackersStep({super.key});

  String _subtitleFor(TrackerServiceId service) => switch (service) {
        TrackerServiceId.anilist => 'Progress, statuses & ratings',
        TrackerServiceId.mal => 'Two-way manga list sync & import',
        TrackerServiceId.kitsu => 'Two-way manga list sync & import',
        TrackerServiceId.mangaupdates => 'Reading lists & chapter sync',
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final tracker = context.watch<TrackerProvider>();
    final hairline = context.komaHairline(Colors.white.withValues(alpha: 0.08));

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sync your progress',
            style: context.komaText.display.copyWith(
              height: 1.15,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Optionally connect one or more trackers. You can link, import, or bulk-push your whole library anytime in Integrations.',
            style: context.komaText.bodySmall.copyWith(
              color: colors.textMuted,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          for (final service in TrackerServiceId.values) ...[
            Builder(
              builder: (ctx) {
                final connected = tracker.isConnectedTo(service);
                final account = tracker.accountFor(service);
                return Material(
                  key: Key('onboarding_tracker_${service.id}'),
                  color: colors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(
                      color: connected
                          ? colors.primary.withValues(alpha: 0.45)
                          : hairline,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        TrackerLogo(
                          service: service,
                          size: 38,
                          borderRadius: 10,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                service.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.komaText.bodyStrong,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                connected && (account?.username.isNotEmpty ?? false)
                                    ? account!.username
                                    : _subtitleFor(service),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.komaText.meta.copyWith(
                                  color: connected
                                      ? colors.primary
                                      : colors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (connected)
                          Icon(
                            Icons.check_circle_rounded,
                            size: 22,
                            color: colors.primary,
                          )
                        else
                          OutlinedButton(
                            key: Key('onboarding_connect_${service.id}'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(84, 38),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              foregroundColor: colors.textPrimary,
                              side: BorderSide(color: hairline),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: () =>
                                startTrackerConnectFlow(ctx, service),
                            child: const Text('Connect'),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}
