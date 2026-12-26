import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/tracker_provider.dart';
import '../screens/integrations/anilist_login_webview.dart';
import '../screens/integrations/mal_login_webview.dart';
import '../widgets/tracker_credential_sheet.dart';
import 'anilist/anilist_oauth.dart' show isAniListConfigured;
import 'mal/mal_oauth.dart' show isMalConfigured;
import 'tracker_service_id.dart';

/// Launches the zero-secret OAuth WebView or credential sign-in sheet for
/// [service] and connects it on [TrackerProvider].
///
/// Shared between [IntegrationsScreen] and first-run onboarding so both paths
/// keep identical OAuth, PKCE, and error-reporting behavior.
Future<bool> startTrackerConnectFlow(
  BuildContext context,
  TrackerServiceId service, {
  bool? isAniListConfiguredOverride,
  bool? isMalConfiguredOverride,
}) async {
  final provider = context.read<TrackerProvider>();
  switch (service) {
    case TrackerServiceId.anilist:
      if (!(isAniListConfiguredOverride ?? isAniListConfigured)) {
        provider.reportError(
          'AniList OAuth is not configured in this build '
          '(missing client ID). Rebuild with '
          '--dart-define=ANILIST_CLIENT_ID=<your-id> (no client secret needed).',
        );
        return false;
      }
      final result = await Navigator.of(context).push<AniListOAuthResult>(
        MaterialPageRoute(builder: (_) => const AniListLoginWebview()),
      );
      if (result != null && result.value.isNotEmpty && context.mounted) {
        return provider.completeConnect(
          result.value,
          isImplicitToken: result.isAccessToken,
        );
      }
      return false;
    case TrackerServiceId.mal:
      if (!(isMalConfiguredOverride ?? isMalConfigured)) {
        provider.reportError(
          'MyAnimeList OAuth is not configured in this build (missing client ID). '
          'Rebuild with --dart-define=MAL_CLIENT_ID=<your-id> (PKCE needs no client secret).',
        );
        return false;
      }
      final result = await Navigator.of(context).push<MalOAuthResult>(
        MaterialPageRoute(builder: (_) => const MalLoginWebview()),
      );
      if (result != null && context.mounted) {
        return provider.connectMal(
          code: result.code,
          codeVerifier: result.codeVerifier,
        );
      }
      return false;
    case TrackerServiceId.kitsu:
    case TrackerServiceId.mangaupdates:
      var connected = false;
      await showTrackerCredentialSheet(
        context,
        service: service,
        onSubmit: (username, password) async {
          final ok = service == TrackerServiceId.kitsu
              ? await provider.connectKitsu(
                  username: username,
                  password: password,
                )
              : await provider.connectMangaUpdates(
                  username: username,
                  password: password,
                );
          if (ok) connected = true;
          return ok ? null : (provider.lastError ?? 'Could not sign in.');
        },
      );
      return connected;
  }
}
